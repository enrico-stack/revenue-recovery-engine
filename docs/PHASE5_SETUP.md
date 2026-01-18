# Phase 5: Optimization Setup Guide

## Overview

Phase 5 adds advanced optimization capabilities:
- WhatsApp Business API channel for high-touch communication
- Browse abandonment detection and recovery
- A/B testing framework with statistical significance
- Extended analytics and performance tracking

## Prerequisites

- Phases 1-4 completed and working
- Meta Business account with WhatsApp Business API access
- WhatsApp Business phone number verified
- Browse tracking script deployed on your website

---

## Step 1: Database Migration

Run the Phase 5 migration in Supabase SQL Editor:

```sql
-- Run: supabase/migrations/007_phase5_optimization.sql
```

This adds:
- `browse_events` table for tracking visitor behavior
- `browse_sessions` table for session aggregation
- `ab_tests` table for test definitions
- `ab_test_variants` table for variant configuration
- `ab_test_assignments` table for tracking assignments
- `whatsapp_messages` table for delivery tracking
- Functions: `update_browse_session()`, `calculate_browse_intent_score()`, `assign_ab_test_variant()`, `record_ab_conversion()`, `get_ab_test_results()`, `conclude_ab_test()`
- Views: `v_browse_funnel`, `v_ab_test_summary`, `v_whatsapp_performance`

---

## Step 2: WhatsApp Business API Setup

### Create Meta Business App:

1. Go to [Meta for Developers](https://developers.facebook.com/)
2. Create a new app → Select "Business" type
3. Add WhatsApp product to your app
4. Complete business verification

### Get WhatsApp Credentials:

1. In your Meta app dashboard, go to WhatsApp → API Setup
2. Note your **Phone Number ID**
3. Generate a **Permanent Access Token**:
   - Go to Business Settings → System Users
   - Create a system user with WhatsApp permissions
   - Generate a token with `whatsapp_business_messaging` permission

### Create Message Templates:

WhatsApp requires pre-approved templates. Create these in Meta Business Manager:

| Template Name | Category | Purpose |
|---------------|----------|---------|
| `cart_reminder` | Marketing | Standard cart abandonment |
| `vip_whatsapp` | Marketing | VIP customer outreach |
| `payment_reminder` | Utility | Payment failure notification |
| `chatbot_handoff` | Utility | Transfer to AI chatbot |

Example template structure:
```
Template Name: cart_reminder
Category: Marketing
Language: English

Header: Image (product image placeholder)
Body: Hi {{1}}, you left some items in your cart worth {{2}}.
      Complete your order and save {{3}}% with code: {{4}}
Button: Visit Cart → {{5}}
```

### Configure Webhook:

1. In Meta app dashboard, go to WhatsApp → Configuration
2. Set Callback URL: `https://your-n8n.com/webhook/whatsapp-status`
3. Set Verify Token: (same as your n8n auth key)
4. Subscribe to: `messages`, `message_deliveries`, `message_reads`

---

## Step 3: Browse Tracking Setup

### Deploy Tracking Script:

Add this script to your website (all pages):

```html
<script>
(function() {
  const RRE_ENDPOINT = 'https://your-n8n.com/webhook/browse-event';
  const RRE_AUTH = 'your-auth-key';

  // Generate or retrieve session ID
  let sessionId = sessionStorage.getItem('rre_session');
  if (!sessionId) {
    sessionId = 'sess_' + Date.now() + '_' + Math.random().toString(36).substr(2, 9);
    sessionStorage.setItem('rre_session', sessionId);
  }

  // Get or create visitor ID
  let visitorId = localStorage.getItem('rre_visitor');
  if (!visitorId) {
    visitorId = 'vis_' + Date.now() + '_' + Math.random().toString(36).substr(2, 9);
    localStorage.setItem('rre_visitor', visitorId);
  }

  // Track page view
  function trackEvent(eventType, data = {}) {
    const payload = {
      session_id: sessionId,
      visitor_id: visitorId,
      customer_email: window.customerEmail || null, // Set this if user is logged in
      event_type: eventType,
      page_url: window.location.href,
      page_title: document.title,
      device_type: /Mobile|Android|iPhone/i.test(navigator.userAgent) ? 'mobile' :
                   /Tablet|iPad/i.test(navigator.userAgent) ? 'tablet' : 'desktop',
      referrer: document.referrer,
      ...data
    };

    navigator.sendBeacon(RRE_ENDPOINT + '?auth=' + RRE_AUTH, JSON.stringify(payload));
  }

  // Track page view on load
  trackEvent('page_view');

  // Track product views (call from product page)
  window.rreTrackProduct = function(productId, productName, price) {
    trackEvent('product_view', {
      product_id: productId,
      product_name: productName,
      product_price: price
    });
  };

  // Track exit intent
  document.addEventListener('mouseout', function(e) {
    if (e.clientY < 10 && !sessionStorage.getItem('rre_exit_tracked')) {
      sessionStorage.setItem('rre_exit_tracked', 'true');
      trackEvent('exit_intent');
    }
  });

  // Track session end
  window.addEventListener('beforeunload', function() {
    trackEvent('session_end', {
      total_time_on_site: Math.round((Date.now() - parseInt(sessionId.split('_')[1])) / 1000)
    });
  });
})();
</script>
```

### Platform-Specific Integration:

**Shopify:**
Add to `theme.liquid` before `</head>`:
```liquid
{% if customer %}
<script>window.customerEmail = '{{ customer.email }}';</script>
{% endif %}
```

On product pages, call:
```liquid
<script>
  rreTrackProduct('{{ product.id }}', '{{ product.title }}', {{ product.price | money_without_currency }});
</script>
```

**WooCommerce:**
Add to `functions.php`:
```php
add_action('wp_footer', function() {
  if (is_user_logged_in()) {
    $user = wp_get_current_user();
    echo '<script>window.customerEmail = "' . esc_js($user->user_email) . '";</script>';
  }
});
```

On product pages:
```php
add_action('woocommerce_after_single_product', function() {
  global $product;
  echo '<script>rreTrackProduct("' . $product->get_id() . '", "' . esc_js($product->get_name()) . '", ' . $product->get_price() . ');</script>';
});
```

---

## Step 4: Environment Variables

Add these to your n8n environment:

```env
# WhatsApp Business API
WHATSAPP_PHONE_NUMBER_ID=123456789012345
WHATSAPP_ACCESS_TOKEN=EAAG...long-token...
WHATSAPP_VERIFY_TOKEN=your-verify-token

# Browse abandonment
BROWSE_MIN_INTENT_SCORE=40
BROWSE_SESSION_TIMEOUT_MINUTES=30

# A/B Testing
AB_DEFAULT_CONFIDENCE_LEVEL=0.95
AB_MIN_SAMPLE_SIZE=100
```

---

## Step 5: Import Phase 5 Workflows

Import these workflows and update credential IDs:

1. `RRE-32-Channel-WhatsApp.json`
2. `RRE-04-Browse-Abandonment.json`
3. `RRE-60-AB-Test-Manager.json`

### Credential ID Placeholders to Replace:

| Placeholder | Credential |
|-------------|------------|
| `SUPABASE_CREDENTIALS_ID` | Supabase PostgreSQL |
| `N8N_INTERNAL_AUTH_ID` | n8n Internal Auth |

---

## Step 6: Activate Workflows

Activate in this order:

1. RRE-32-Channel-WhatsApp (channel for other workflows)
2. RRE-04-Browse-Abandonment
3. RRE-60-AB-Test-Manager

---

## WhatsApp Channel Details

### Template Types:

| Template | Purpose | Variables |
|----------|---------|-----------|
| `cart_reminder` | Standard abandonment | name, cart_value, discount_percent, discount_code, cart_url |
| `vip_whatsapp` | VIP outreach | name, cart_value, discount_percent, discount_code, cart_url |
| `payment_reminder` | Payment failure | name, order_amount, update_url |
| `chatbot_handoff` | AI chatbot intro | name, chatbot_url |

### Rate Limiting:

- Maximum 2 WhatsApp messages per customer per day
- Minimum 6 hours between messages
- Rate limits are checked before sending

### Status Tracking:

WhatsApp messages go through these statuses:
1. `pending` - Message created
2. `sent` - Accepted by WhatsApp
3. `delivered` - Delivered to device
4. `read` - Read by recipient
5. `failed` - Delivery failed

### Webhook Callback:

The status webhook receives updates from Meta:
```json
{
  "entry": [{
    "changes": [{
      "value": {
        "statuses": [{
          "id": "wamid.xxx",
          "status": "delivered",
          "timestamp": "1234567890"
        }]
      }
    }]
  }]
}
```

---

## Browse Abandonment Details

### Intent Score Calculation:

| Signal | Points |
|--------|--------|
| Products viewed (1-3+) | 10-30 |
| Time on site (1-5+ min) | 5-25 |
| Max product price viewed | 10-20 |
| Exit intent detected | 15 |
| Reached cart page | 20 |
| Started checkout | 25 |
| Known customer | 10 |

**Minimum score to create case: 40 points**

### Event Types:

| Event | Trigger |
|-------|---------|
| `page_view` | Any page load |
| `product_view` | Product page viewed |
| `category_view` | Category page viewed |
| `cart_view` | Cart page viewed |
| `checkout_start` | Checkout initiated |
| `exit_intent` | Mouse leaves viewport |
| `session_end` | Tab closed / navigated away |

### Session Aggregation:

Browse events are aggregated into sessions. A session ends when:
- User navigates away (session_end event)
- Exit intent is detected
- 30 minutes of inactivity

---

## A/B Testing Framework

### Test Types:

| Type | What it Tests |
|------|---------------|
| `subject_line` | Email subject variations |
| `email_content` | Email body/design variations |
| `discount_amount` | Different discount percentages |
| `send_time` | Timing of first message |
| `channel_order` | Sequence of channels used |
| `sequence_timing` | Delay between steps |
| `landing_page` | Cart recovery page design |

### Creating a Test:

```bash
curl -X POST https://your-n8n.com/webhook/ab-test/create \
  -H "Authorization: Bearer your-auth-key" \
  -H "Content-Type: application/json" \
  -d '{
    "test_name": "Subject Line Test Q1",
    "test_type": "subject_line",
    "sequence_type": "standard_cart",
    "variants": [
      {
        "variant_name": "Control",
        "is_control": true,
        "traffic_percentage": 50,
        "content": {
          "subject": "You left something behind"
        }
      },
      {
        "variant_name": "Urgency",
        "is_control": false,
        "traffic_percentage": 50,
        "content": {
          "subject": "Your cart expires in 24 hours!"
        }
      }
    ],
    "target_sample_size": 1000
  }'
```

### Assigning Variants:

When a recovery case is created, call the assign endpoint:

```bash
curl -X POST https://your-n8n.com/webhook/ab-test/assign \
  -H "Authorization: Bearer your-auth-key" \
  -H "Content-Type: application/json" \
  -d '{
    "test_id": "uuid-of-test",
    "case_id": "uuid-of-case",
    "customer_id": "uuid-of-customer"
  }'
```

Response:
```json
{
  "assignment_id": "uuid",
  "variant_id": "uuid",
  "variant_name": "Urgency",
  "is_control": false,
  "content": {
    "subject": "Your cart expires in 24 hours!"
  },
  "already_assigned": false
}
```

### Recording Conversions:

When a case converts, the A/B test manager is notified via the conversion tracker. You can also manually record:

```bash
curl -X POST https://your-n8n.com/webhook/ab-test/record \
  -H "Authorization: Bearer your-auth-key" \
  -H "Content-Type: application/json" \
  -d '{
    "case_id": "uuid-of-case",
    "conversion_value": 149.99
  }'
```

### Getting Results:

```bash
curl -X GET "https://your-n8n.com/webhook/ab-test/results?test_id=uuid" \
  -H "Authorization: Bearer your-auth-key"
```

Response includes statistical significance calculation:
```json
{
  "test_name": "Subject Line Test Q1",
  "status": "active",
  "variants": [
    {
      "name": "Control",
      "impressions": 523,
      "conversions": 47,
      "conversion_rate": 8.99,
      "lift_vs_control": 0
    },
    {
      "name": "Urgency",
      "impressions": 519,
      "conversions": 62,
      "conversion_rate": 11.95,
      "lift_vs_control": 32.93
    }
  ],
  "statistical_significance": {
    "z_score": 1.62,
    "is_significant": false,
    "confidence_level": "85%",
    "recommendation": "Continue test - need more data for 95% confidence"
  }
}
```

### Concluding a Test:

When you have enough data:

```bash
curl -X POST https://your-n8n.com/webhook/ab-test/conclude \
  -H "Authorization: Bearer your-auth-key" \
  -H "Content-Type: application/json" \
  -d '{
    "test_id": "uuid-of-test",
    "reason": "Reached statistical significance"
  }'
```

---

## Integration with Existing Workflows

### Update Case Router (RRE-13):

Add A/B test assignment in the routing flow:

```javascript
// After determining sequence type, check for active A/B tests
const activeTests = await getActiveTests(sequenceType);
for (const test of activeTests) {
  const assignment = await assignVariant(test.id, caseId);
  // Store assignment in case metadata
  caseMetadata.ab_assignments = caseMetadata.ab_assignments || {};
  caseMetadata.ab_assignments[test.test_type] = assignment;
}
```

### Update Email Channel (RRE-30):

Check for subject line tests before sending:

```javascript
// Get A/B assignment for subject_line test
const subjectAssignment = caseMetadata?.ab_assignments?.subject_line;
const subject = subjectAssignment?.content?.subject || defaultSubject;
```

### Update Conversion Tracker (RRE-40):

Record A/B conversions when recovery is attributed:

```javascript
// After marking case as recovered
await fetch(webhookUrl + '/webhook/ab-test/record', {
  method: 'POST',
  headers: { 'Authorization': 'Bearer ' + authKey },
  body: JSON.stringify({
    case_id: caseId,
    conversion_value: orderValue
  })
});
```

---

## Testing

### Test 1: WhatsApp Channel

```bash
curl -X POST https://your-n8n.com/webhook/whatsapp-send \
  -H "Authorization: Bearer your-auth-key" \
  -H "Content-Type: application/json" \
  -d '{
    "case_id": "test-uuid",
    "customer_id": "test-customer-uuid",
    "phone_number": "+1234567890",
    "template_type": "cart_reminder",
    "customer_name": "Test User",
    "cart_value": "€149.99",
    "discount_percent": "10",
    "discount_code": "TEST10",
    "cart_url": "https://store.com/cart/recover/abc"
  }'
```

### Test 2: Browse Event

```bash
curl -X POST https://your-n8n.com/webhook/browse-event \
  -H "Authorization: Bearer your-auth-key" \
  -H "Content-Type: application/json" \
  -d '{
    "session_id": "sess_test_123",
    "visitor_id": "vis_test_456",
    "customer_email": "test@example.com",
    "event_type": "product_view",
    "page_url": "https://store.com/product/test",
    "product_id": "123",
    "product_name": "Test Product",
    "product_price": 99.99,
    "device_type": "desktop"
  }'
```

### Test 3: A/B Test Creation

```bash
curl -X POST https://your-n8n.com/webhook/ab-test/create \
  -H "Authorization: Bearer your-auth-key" \
  -H "Content-Type: application/json" \
  -d '{
    "test_name": "Test Subject Lines",
    "test_type": "subject_line",
    "variants": [
      {"variant_name": "Control", "is_control": true, "traffic_percentage": 50, "content": {"subject": "A"}},
      {"variant_name": "Challenger", "is_control": false, "traffic_percentage": 50, "content": {"subject": "B"}}
    ]
  }'
```

---

## Monitoring

### SQL Queries:

```sql
-- WhatsApp delivery performance
SELECT * FROM v_whatsapp_performance
WHERE date >= CURRENT_DATE - INTERVAL '7 days';

-- Browse abandonment funnel
SELECT * FROM v_browse_funnel
WHERE date >= CURRENT_DATE - INTERVAL '7 days';

-- Active A/B tests
SELECT * FROM v_ab_test_summary
WHERE status = 'active';

-- High intent sessions without recovery
SELECT
    bs.session_id,
    bs.visitor_id,
    c.email,
    bs.intent_score,
    bs.products_viewed,
    bs.max_product_price,
    bs.started_at
FROM browse_sessions bs
LEFT JOIN customers c ON c.id = bs.customer_id
WHERE bs.intent_score >= 50
  AND bs.recovery_case_id IS NULL
  AND bs.started_at >= NOW() - INTERVAL '24 hours'
ORDER BY bs.intent_score DESC;

-- A/B test statistical power
SELECT
    t.test_name,
    v.variant_name,
    v.impressions,
    v.conversions,
    ROUND(v.conversion_rate * 100, 2) as conv_rate_pct,
    CASE
        WHEN v.impressions >= t.min_sample_per_variant THEN 'Sufficient'
        ELSE 'Need ' || (t.min_sample_per_variant - v.impressions) || ' more'
    END as sample_status
FROM ab_tests t
JOIN ab_test_variants v ON v.test_id = t.id
WHERE t.status = 'active'
ORDER BY t.test_name, v.is_control DESC;
```

---

## Troubleshooting

### WhatsApp Messages Not Sending

1. Verify phone number ID and access token
2. Check template is approved in Meta Business Manager
3. Verify phone number is in E.164 format (+1234567890)
4. Check Meta Graph API errors in response
5. Ensure 24-hour messaging window rules are followed

### Browse Events Not Recording

1. Verify tracking script is loaded on all pages
2. Check browser console for JavaScript errors
3. Verify webhook endpoint is correct
4. Check auth key matches
5. Test with sendBeacon in browser dev tools

### A/B Test Assignments Not Working

1. Verify test status is 'active'
2. Check variant traffic percentages sum to 100
3. Verify case_id is valid UUID
4. Check for existing assignments (same case won't be re-assigned)

### Statistical Significance Never Reached

1. Check sample size - need minimum 100 per variant
2. Verify conversions are being recorded
3. Effect size may be too small to detect
4. Consider extending test duration or increasing traffic

---

## Best Practices

### WhatsApp:

1. **Template Quality** - Write compelling templates that add value
2. **Timing** - Send during business hours (local time)
3. **Frequency** - Respect the 2/day limit, prefer quality over quantity
4. **Personalization** - Use customer name and specific cart details
5. **Clear CTA** - Make the recovery action obvious

### Browse Abandonment:

1. **Privacy** - Respect user consent and GDPR requirements
2. **Threshold Tuning** - Adjust intent score threshold based on conversion data
3. **Session Timeout** - 30 minutes works well for most sites
4. **Product Coverage** - Ensure tracking fires on all product pages
5. **Mobile** - Test thoroughly on mobile devices

### A/B Testing:

1. **One Variable** - Test one thing at a time for clear results
2. **Sample Size** - Calculate required sample size before starting
3. **Duration** - Run tests for at least one full week (day-of-week effects)
4. **Segment Equally** - Ensure random assignment is working properly
5. **Document** - Record why tests were started and concluded

---

## Phase 5 Complete!

With Phase 5 complete, your Revenue Recovery Engine now includes:

- **Phase 1**: Core cart recovery (Shopify, WooCommerce)
- **Phase 2**: Multi-channel (Email, SMS) + Payment failure recovery
- **Phase 3**: AI scoring and chatbot
- **Phase 4**: VIP treatment and analytics
- **Phase 5**: WhatsApp, browse abandonment, A/B testing

### Next Steps:

1. **Monitor Performance** - Use the analytics views daily
2. **Run A/B Tests** - Continuously optimize your recovery sequences
3. **Tune Intent Scores** - Adjust based on actual conversion data
4. **Expand Templates** - Create more WhatsApp template variations
5. **Scale Carefully** - Monitor API limits as volume increases
