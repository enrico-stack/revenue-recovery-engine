# Phase 3: AI Enhancement Setup Guide

## Overview

Phase 3 adds intelligent, AI-powered features:
- GPT-4o-based recovery scoring with intent analysis
- AI-powered chatbot for objection handling
- Intelligent case routing based on AI insights
- VIP alerts for high-value cases

## Prerequisites

- Phase 1 and Phase 2 completed and working
- OpenAI API account with GPT-4o access
- Telegram Bot (for chatbot escalation alerts)
- Slack Workspace (for VIP alerts)

---

## Step 1: Database Migration

Run the Phase 3 migration in Supabase SQL Editor:

```sql
-- Run: supabase/migrations/005_phase3_ai_features.sql
```

This adds:
- AI scoring columns to `recovery_cases`
- Enhanced `chatbot_sessions` columns
- `ai_scoring_log` table for analytics
- `log_ai_scoring()` function
- `get_chatbot_session_context()` function
- `update_chatbot_session()` function
- `close_chatbot_session()` function
- Analytics views for AI and chatbot performance

---

## Step 2: New Credentials

### OpenAI API
- **Type**: OpenAI API
- **Name**: `OpenAI API`
- **API Key**: Your OpenAI API key (sk-xxx)

### Telegram Bot (for escalation)
1. Create a bot via @BotFather on Telegram
2. Get the bot token
3. Create a support group and add the bot
4. Get the chat ID using: `https://api.telegram.org/bot<TOKEN>/getUpdates`

---

## Step 3: Environment Variables

Add these to your n8n environment:

```env
# OpenAI
OPENAI_API_KEY=sk-xxx  # Also needed in credentials

# Telegram (for chatbot escalation)
TELEGRAM_BOT_TOKEN=123456:ABC-xxx
TELEGRAM_SUPPORT_CHAT_ID=-100123456789

# Slack (for VIP alerts)
SLACK_WEBHOOK_URL=https://hooks.slack.com/services/xxx/xxx/xxx

# Store Info (for chatbot context)
STORE_NAME=Your Store Name
FREE_SHIPPING_THRESHOLD=75
```

---

## Step 4: Import Phase 3 Workflows

Import these workflows and update credential IDs:

1. `RRE-12-AI-Scoring-Engine.json`
2. `RRE-33-Recovery-Chatbot.json`
3. `RRE-13-Case-Router.json`

### Credential ID Placeholders to Replace:

| Placeholder | Credential |
|-------------|------------|
| `OPENAI_CREDENTIALS_ID` | OpenAI API |
| `SUPABASE_CREDENTIALS_ID` | Supabase PostgreSQL |
| `N8N_INTERNAL_AUTH_ID` | n8n Internal Auth |

---

## Step 5: Update Orchestrator Integration

Modify `RRE-10-Central-Orchestrator.json` to call the AI Scoring Engine and Case Router:

### After "Check for Existing Case" node, add HTTP Request to AI Scoring:

```javascript
// Call AI Scoring Engine
{
  "method": "POST",
  "url": "{{ $env.N8N_WEBHOOK_BASE_URL }}/webhook/ai-score-case",
  "body": {
    "case_id": "{{ $json.case_id }}",
    "customer": {
      "id": "{{ $json.customer_id }}",
      "email": "{{ $json.customer_email }}",
      "tier": "{{ $json.customer_tier }}",
      "total_orders": {{ $json.total_orders }},
      "lifetime_value": {{ $json.lifetime_value }},
      "email_opt_in": {{ $json.email_opt_in }},
      "sms_opt_in": {{ $json.sms_opt_in }}
    },
    "cart": {
      "value": {{ $json.cart_value }},
      "currency": "{{ $json.cart_currency }}",
      "items": {{ JSON.stringify($json.cart_items) }},
      "abandoned_url": "{{ $json.abandoned_url }}"
    },
    "case_type": "{{ $json.case_type }}",
    "source_platform": "{{ $json.source_platform }}"
  }
}
```

### Then call Case Router with scoring results:

```javascript
// Call Case Router
{
  "method": "POST",
  "url": "{{ $env.N8N_WEBHOOK_BASE_URL }}/webhook/route-case",
  "body": {
    "case_id": "{{ $json.case_id }}",
    "customer_id": "{{ $json.customer_id }}",
    "case_type": "{{ $json.case_type }}",
    "ai_score": {{ JSON.stringify($('AI Scoring').item.json.scoring) }},
    "cart_value": {{ $json.cart_value }},
    "cart_currency": "{{ $json.cart_currency }}",
    "customer": {
      "tier": "{{ $json.customer_tier }}",
      "email_opt_in": {{ $json.email_opt_in }},
      "sms_opt_in": {{ $json.sms_opt_in }},
      "whatsapp_opt_in": {{ $json.whatsapp_opt_in || false }}
    },
    "source_platform": "{{ $json.source_platform }}"
  }
}
```

---

## Step 6: Embed Chatbot Widget

Add the chatbot to your checkout pages:

### Widget Code (add to checkout/cart page):

```html
<script>
(function() {
  const CHATBOT_URL = 'https://your-n8n.com/webhook/recovery-chatbot';
  const AUTH_KEY = 'your-internal-auth-key';

  window.RecoveryChatbot = {
    sessionId: null,

    async sendMessage(message, customerData = {}) {
      const response = await fetch(CHATBOT_URL, {
        method: 'POST',
        headers: {
          'Authorization': `Bearer ${AUTH_KEY}`,
          'Content-Type': 'application/json'
        },
        body: JSON.stringify({
          message: message,
          session_id: this.sessionId,
          customer_email: customerData.email,
          customer_id: customerData.id,
          case_id: customerData.caseId,
          channel: 'web_widget'
        })
      });

      const data = await response.json();
      this.sessionId = data.session_id;
      return data;
    }
  };
})();
</script>
```

### Usage Example:

```javascript
// When customer clicks chat button
const response = await RecoveryChatbot.sendMessage(
  "This seems expensive",
  {
    email: "customer@example.com",
    caseId: "{{ recovery_case_id }}"
  }
);

// Display response.response to customer
console.log(response.response);
// If discount offered:
console.log(response.discount_code);
```

---

## Step 7: Activate Workflows

Activate in this order:
1. RRE-12-AI-Scoring-Engine
2. RRE-33-Recovery-Chatbot
3. RRE-13-Case-Router

---

## AI Scoring Engine Details

### What It Analyzes:

1. **Customer History**
   - Previous orders count
   - Lifetime value
   - Previous recovery responses
   - Customer tier

2. **Cart Characteristics**
   - Cart value relative to customer history
   - Product types in cart
   - Number of items

3. **Behavioral Signals**
   - Time on site before abandonment
   - Multiple visits to cart
   - Device type

4. **Contact Preferences**
   - Email opt-in status
   - SMS opt-in status
   - Previous channel engagement

### Output:

```json
{
  "recovery_score": 75,
  "confidence": "high",
  "recommended_strategy": "standard",
  "recommended_channels": ["email", "sms"],
  "recommended_discount": 10,
  "urgency_level": "medium",
  "key_factors": [
    "returning_customer",
    "high_cart_value",
    "previous_recovery"
  ],
  "objections_likely": [
    "price_sensitivity",
    "shipping_cost"
  ],
  "personalization_hints": [
    "Mention free shipping over €75",
    "Reference their favorite category"
  ],
  "reasoning": "Customer has purchased 5 times before..."
}
```

---

## Chatbot Capabilities

### Intent Detection:

| Intent | Trigger Phrases | Response Strategy |
|--------|-----------------|-------------------|
| `price_concern` | "too expensive", "discount", "budget" | Offer discount within limits |
| `size_concern` | "size", "fit", "measurements" | Link to size guide |
| `shipping_concern` | "shipping", "delivery" | Mention free shipping threshold |
| `trust_concern` | "scam", "legit", "authentic" | Share trust signals |
| `thinking` | "think about", "not sure", "later" | Create gentle urgency |
| `ready_to_buy` | "want to buy", "ready", "let's do it" | Provide checkout link |

### Discount Rules:

- Chatbot can generate discounts within case limits
- Uses same discount ladder as sequences
- Codes sync to Shopify/WooCommerce
- Each code is unique and tracked

### Escalation Triggers:

The chatbot automatically escalates to human support (via Telegram) when:
- Customer asks for human/manager
- Mentions complaint, refund, or legal
- Expresses strong negative emotion
- Complex issue detected

---

## Case Router Logic

### Sequence Selection:

| Condition | Sequence | Priority |
|-----------|----------|----------|
| Customer tier = VIP/Platinum | `vip_cart` | High |
| Cart value >= €500 | `vip_cart` | High |
| Score >= 75 + Aggressive strategy | `aggressive_cart` | High |
| Score < 30 OR Gentle strategy | `gentle_cart` | Low |
| Payment failure case | `payment_failure` | High |
| Browse abandonment | `browse_abandonment` | Low |
| Default | `standard_cart` | Normal |

### Discount Limits by Sequence:

| Sequence | Initial | Max |
|----------|---------|-----|
| VIP Cart | 10% | 20% |
| Aggressive | 5% | 15% |
| Standard | 5% | 15% |
| Gentle | 0% | 10% |
| Payment | 0% | 5% |

---

## Testing

### Test 1: AI Scoring

```bash
curl -X POST https://your-n8n.com/webhook/ai-score-case \
  -H "Authorization: Bearer your-auth-key" \
  -H "Content-Type: application/json" \
  -d '{
    "case_id": "test-case-uuid",
    "customer": {
      "id": "test-customer-uuid",
      "email": "test@example.com",
      "tier": "standard",
      "total_orders": 3,
      "lifetime_value": 450
    },
    "cart": {
      "value": 150,
      "currency": "EUR",
      "items": [{"name": "Product A", "quantity": 2, "price": 75}]
    },
    "case_type": "abandoned_cart"
  }'
```

### Test 2: Chatbot

```bash
curl -X POST https://your-n8n.com/webhook/recovery-chatbot \
  -H "Authorization: Bearer your-auth-key" \
  -H "Content-Type: application/json" \
  -d '{
    "message": "This is a bit expensive for me",
    "customer_email": "test@example.com",
    "case_id": "test-case-uuid"
  }'
```

### Test 3: Case Router

```bash
curl -X POST https://your-n8n.com/webhook/route-case \
  -H "Authorization: Bearer your-auth-key" \
  -H "Content-Type: application/json" \
  -d '{
    "case_id": "test-case-uuid",
    "customer_id": "test-customer-uuid",
    "case_type": "abandoned_cart",
    "ai_score": {
      "recovery_score": 75,
      "confidence": "high",
      "recommended_strategy": "standard",
      "recommended_channels": ["email", "sms"],
      "recommended_discount": 10,
      "urgency_level": "medium"
    },
    "cart_value": 250,
    "customer": {
      "tier": "standard",
      "email_opt_in": true,
      "sms_opt_in": true
    }
  }'
```

---

## Monitoring AI Performance

### SQL Queries

```sql
-- AI Scoring performance today
SELECT * FROM v_ai_scoring_analytics
WHERE scoring_date = CURRENT_DATE;

-- Chatbot sessions today
SELECT * FROM v_chatbot_analytics
WHERE session_date = CURRENT_DATE;

-- Cases by AI strategy
SELECT
    recommended_strategy,
    COUNT(*) as total_cases,
    AVG(recovery_score) as avg_score,
    COUNT(*) FILTER (WHERE rc.status = 'recovered') as recovered
FROM recovery_cases rc
WHERE ai_processed_at IS NOT NULL
  AND created_at > NOW() - INTERVAL '7 days'
GROUP BY recommended_strategy;

-- Chatbot conversion funnel
SELECT
    resolution_type,
    COUNT(*) as sessions,
    ROUND(AVG(total_messages), 1) as avg_messages,
    ROUND(AVG(satisfaction_score), 2) as avg_satisfaction
FROM chatbot_sessions
WHERE created_at > NOW() - INTERVAL '7 days'
GROUP BY resolution_type;
```

---

## Troubleshooting

### AI Scoring Not Working

1. Verify OpenAI API key is valid
2. Check you have GPT-4o access (not just GPT-4)
3. Review n8n execution logs for API errors
4. Check rate limits in OpenAI dashboard

### Chatbot Not Responding

1. Verify webhook URL is accessible
2. Check session creation in `chatbot_sessions` table
3. Review conversation_log for errors
4. Ensure customer/case IDs exist in database

### VIP Alerts Not Sending

1. Verify SLACK_WEBHOOK_URL is correct
2. Test webhook directly with Slack
3. Check case is being routed as `vip_cart`
4. Review n8n execution logs

### Escalation Not Working

1. Verify Telegram bot token is valid
2. Check bot is added to support chat
3. Verify TELEGRAM_SUPPORT_CHAT_ID is correct (include -100 prefix for groups)
4. Test bot can send messages to chat

---

## Cost Considerations

### OpenAI API Costs (approximate):

| Operation | Tokens | Cost (GPT-4o) |
|-----------|--------|---------------|
| AI Scoring | ~1,500 | ~$0.015 |
| Chatbot Message | ~800 | ~$0.008 |

**Monthly estimate** (1,000 abandoned carts, 500 chats):
- AI Scoring: ~$15
- Chatbot: ~$40
- **Total: ~$55/month**

### Optimization Tips:

1. Use fallback scoring for low-value carts (<€30)
2. Cache AI scores - don't re-score same case
3. Set chatbot message limits per session
4. Monitor token usage in `ai_scoring_log`
