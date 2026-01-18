# Phase 4: VIP & Analytics Setup Guide

## Overview

Phase 4 adds premium customer treatment and comprehensive reporting:
- VIP cart recovery sequence with immediate alerts
- Real-time VIP alert system (Slack + Email)
- Daily revenue digest reports
- Nightly stats aggregation
- Monthly performance rollups

## Prerequisites

- Phases 1-3 completed and working
- Slack workspace with incoming webhook
- Resend account (for email alerts/digest)

---

## Step 1: Database Migration

Run the Phase 4 migration in Supabase SQL Editor:

```sql
-- Run: supabase/migrations/006_phase4_vip_analytics.sql
```

This adds:
- VIP columns to `recovery_cases`
- `vip_alerts` table
- `monthly_revenue_stats` table
- Additional columns to `daily_revenue_stats`
- Functions: `create_vip_alert()`, `get_vip_cases_needing_attention()`, `get_digest_data()`, `acknowledge_vip_alert()`, `record_manual_followup()`
- Views: `v_vip_dashboard`, `v_channel_performance`, `v_sequence_performance`

---

## Step 2: Slack Setup

### Create Slack Incoming Webhook:

1. Go to [Slack API Apps](https://api.slack.com/apps)
2. Create New App → From scratch
3. Select your workspace
4. Go to **Incoming Webhooks** → Activate
5. Click **Add New Webhook to Workspace**
6. Select the channel for alerts (e.g., #revenue-alerts)
7. Copy the webhook URL

### Recommended Channels:

| Channel | Purpose |
|---------|---------|
| #vip-alerts | Real-time VIP cart alerts |
| #revenue-daily | Daily digest reports |
| #recovery-wins | Celebration of recoveries |

---

## Step 3: Environment Variables

Add these to your n8n environment:

```env
# Slack
SLACK_WEBHOOK_URL=https://hooks.slack.com/services/xxx/xxx/xxx

# Daily Digest Email Recipients (optional, comma-separated)
DIGEST_EMAIL_RECIPIENTS=team@company.com,manager@company.com

# Resend
RESEND_FROM_EMAIL=alerts@yourdomain.com
```

---

## Step 4: Import Phase 4 Workflows

Import these workflows and update credential IDs:

1. `RRE-21-Sequence-VIP-Cart.json`
2. `RRE-51-VIP-Alert.json`
3. `RRE-50-Daily-Digest.json`
4. `RRE-52-Stats-Aggregator.json`

### Credential ID Placeholders to Replace:

| Placeholder | Credential |
|-------------|------------|
| `SUPABASE_CREDENTIALS_ID` | Supabase PostgreSQL |
| `N8N_INTERNAL_AUTH_ID` | n8n Internal Auth |
| `RESEND_CREDENTIALS_ID` | Resend API |

---

## Step 5: Configure VIP Triggers

### Update Case Router (RRE-13):

The Case Router already routes to VIP sequence when:
- Cart value >= €500
- Customer tier = VIP or Platinum

Ensure the router calls the VIP sequence webhook:

```javascript
// In RRE-13-Case-Router "Determine Sequence" node
if (isVIP || isHighValue) {
  sequenceType = 'vip_cart';
  priority = 'high';
  sequenceWebhook = '/webhook/vip-sequence';
}
```

### Update Orchestrator:

After routing, call the VIP sequence for VIP cases:

```javascript
// If routing returns vip_cart sequence
if (routingResult.sequence_type === 'vip_cart') {
  // Call VIP sequence webhook
  await fetch(webhookUrl + '/webhook/vip-sequence', {
    method: 'POST',
    body: JSON.stringify(caseData)
  });
}
```

---

## Step 6: Activate Workflows

Activate in this order:

1. RRE-51-VIP-Alert (dependency for VIP Sequence)
2. RRE-21-Sequence-VIP-Cart
3. RRE-52-Stats-Aggregator
4. RRE-50-Daily-Digest

---

## VIP Sequence Details

### Step-by-Step Flow:

```
Cart Abandoned (€500+ or VIP customer)
           │
           ▼
    ┌──────────────────┐
    │ Immediate Alert  │ ──▶ Slack notification to team
    │   (30 seconds)   │
    └──────────────────┘
           │
           ▼
    ┌──────────────────┐
    │  Create 10%      │ ──▶ Discount code synced to platforms
    │  Discount Code   │
    └──────────────────┘
           │
           ▼
    ┌──────────────────┐
    │  Send VIP Email  │ ──▶ Personal message + 10% code
    │    (Step 0)      │
    └──────────────────┘
           │
           ▼
    ┌──────────────────┐
    │  Send VIP SMS    │ ──▶ Quick reminder (if opted in)
    │  (if available)  │
    └──────────────────┘
           │
           ▼
    Schedule Step 1 (4 hours) ──▶ Standard processor handles
```

### VIP Timeline:

| Step | Timing | Action |
|------|--------|--------|
| 0 | Immediate | Slack alert + Email + SMS (10% off) |
| 1 | 4 hours | Follow-up email |
| 2 | 24 hours | WhatsApp + 15% off |
| 3 | 48 hours | Final email + 20% + free shipping |

### VIP Email Templates:

Create these templates in your email channel (RRE-30):

| Template | Purpose |
|----------|---------|
| `vip_reminder_1` | Initial personal outreach |
| `vip_reminder_2` | Follow-up with value proposition |
| `vip_sms` | Short SMS reminder |
| `vip_whatsapp` | WhatsApp personal message |
| `vip_final` | Premium final offer |

---

## Alert Types

| Alert Type | Trigger | Urgency |
|------------|---------|---------|
| `vip_abandonment` | VIP abandons cart | High |
| `vip_recovered` | VIP completes purchase | Info |
| `vip_escalation` | Chatbot escalates VIP | Critical |
| `high_value_cart` | Cart >= €500 | High |
| `vip_no_response` | 24h no engagement | High |
| `payment_failure_vip` | VIP payment fails | Critical |

### Alert API:

```bash
curl -X POST https://your-n8n.com/webhook/vip-alert \
  -H "Authorization: Bearer your-auth-key" \
  -H "Content-Type: application/json" \
  -d '{
    "alert_type": "vip_abandonment",
    "case_id": "uuid",
    "customer_id": "uuid",
    "customer_name": "Jane Smith",
    "customer_email": "jane@company.com",
    "customer_tier": "platinum",
    "lifetime_value": 8500,
    "cart_value": 750,
    "cart_currency": "EUR",
    "message": "Platinum customer, 12 previous orders",
    "send_slack": true,
    "send_email": true,
    "email_recipients": ["vip-team@company.com"]
  }'
```

---

## Daily Digest

### Schedule:
Runs daily at **9:00 AM** (server timezone)

### Report Contents:

**Revenue Section:**
- Total recovered revenue
- Trend indicator (up/down vs 7-day average)
- Recovery rate with trend

**Email Performance:**
- Emails sent
- Open rate
- Click rate

**Top 5 Recoveries:**
- Customer name/email
- Amount recovered
- Channel used

**VIP Attention Needed:**
- VIP cases not contacted in 12+ hours
- Cart value at risk

**7-Day Summary:**
- Total cases
- Total recovered
- Cumulative revenue

### Customize Schedule:

Edit the cron expression in RRE-50-Daily-Digest:
```
0 9 * * *   # 9 AM daily
0 9 * * 1-5 # 9 AM weekdays only
0 9,17 * * * # 9 AM and 5 PM
```

---

## Stats Aggregator

### Schedule:
Runs nightly at **1:00 AM** (server timezone)

### Functions:

1. **Daily Stats Aggregation**
   - Counts from recovery_cases, touchpoints, discount_codes
   - Upserts into daily_revenue_stats

2. **Cleanup Tasks**
   - Expires cases past expires_at
   - Closes abandoned chatbot sessions

3. **Monthly Rollup**
   - Updates monthly_revenue_stats
   - Calculates running averages

### Manual Backfill:

To backfill a specific date, trigger the workflow manually and modify the date calculation:

```javascript
// In "Calculate Date Range" node, temporarily change:
const yesterday = new Date('2024-01-15'); // Specific date
```

---

## Analytics Views

### VIP Dashboard:

```sql
SELECT * FROM v_vip_dashboard;
```

Returns:
- Active VIP cases
- At-risk value
- Cases needing attention
- VIP recovery rate

### Channel Performance (30 days):

```sql
SELECT * FROM v_channel_performance;
```

Returns per channel per day:
- Sent count
- Open rate
- Click rate

### Sequence Performance (30 days):

```sql
SELECT * FROM v_sequence_performance;
```

Returns per sequence type:
- Total cases
- Recovery rate
- Average discount used
- Total recovered revenue

---

## Testing

### Test 1: VIP Sequence

```bash
curl -X POST https://your-n8n.com/webhook/vip-sequence \
  -H "Authorization: Bearer your-auth-key" \
  -H "Content-Type: application/json" \
  -d '{
    "case_id": "test-case-uuid",
    "customer_id": "test-customer-uuid",
    "customer": {
      "email": "test@example.com",
      "phone": "+1234567890",
      "full_name": "Test VIP",
      "tier": "vip",
      "lifetime_value": 5000,
      "email_opt_in": true,
      "sms_opt_in": true
    },
    "cart_value": 650,
    "cart_currency": "EUR",
    "abandoned_url": "https://store.com/checkout/recover/abc123"
  }'
```

### Test 2: VIP Alert

```bash
curl -X POST https://your-n8n.com/webhook/vip-alert \
  -H "Authorization: Bearer your-auth-key" \
  -H "Content-Type: application/json" \
  -d '{
    "alert_type": "high_value_cart",
    "case_id": "test-uuid",
    "customer_name": "Test Customer",
    "customer_email": "test@example.com",
    "cart_value": 899,
    "message": "Testing VIP alert system"
  }'
```

### Test 3: Manual Digest Trigger

In n8n, go to RRE-50-Daily-Digest and click "Execute Workflow" to send a test digest.

---

## Monitoring

### SQL Queries:

```sql
-- Today's VIP cases
SELECT * FROM recovery_cases
WHERE is_vip_case = TRUE
  AND created_at >= CURRENT_DATE;

-- Unacknowledged VIP alerts
SELECT * FROM vip_alerts
WHERE acknowledged_at IS NULL
ORDER BY created_at DESC;

-- This month's performance
SELECT * FROM monthly_revenue_stats
WHERE stat_month = DATE_TRUNC('month', CURRENT_DATE);

-- VIP recovery rate trend
SELECT
    DATE(created_at) as date,
    COUNT(*) as total,
    COUNT(*) FILTER (WHERE status = 'recovered') as recovered,
    ROUND(
        (COUNT(*) FILTER (WHERE status = 'recovered')::DECIMAL / COUNT(*)) * 100,
        1
    ) as rate
FROM recovery_cases
WHERE is_vip_case = TRUE
  AND created_at >= CURRENT_DATE - INTERVAL '14 days'
GROUP BY DATE(created_at)
ORDER BY date DESC;
```

---

## Troubleshooting

### Slack Alerts Not Sending

1. Verify SLACK_WEBHOOK_URL is correct
2. Test webhook directly:
   ```bash
   curl -X POST $SLACK_WEBHOOK_URL \
     -H "Content-Type: application/json" \
     -d '{"text": "Test message"}'
   ```
3. Check Slack app permissions
4. Review n8n execution logs

### Digest Missing Data

1. Verify Stats Aggregator ran (check 1 AM executions)
2. Check daily_revenue_stats table has yesterday's row
3. Ensure database queries have data in range
4. Run Stats Aggregator manually to backfill

### VIP Sequence Not Triggering

1. Verify Case Router is routing to vip_cart
2. Check cart_value >= 500 or customer_tier is VIP
3. Ensure VIP sequence webhook is active
4. Check Orchestrator is calling the sequence

### Monthly Stats Empty

1. Stats Aggregator updates monthly on each run
2. Check daily_revenue_stats has data for current month
3. Run Stats Aggregator manually
4. Verify monthly_revenue_stats table exists

---

## Best Practices

### VIP Handling:

1. **Respond Fast** - Check Slack alerts within 1 hour
2. **Personal Touch** - Consider calling high-value customers
3. **Acknowledge Alerts** - Mark alerts handled in database
4. **Track Manual Followups** - Use record_manual_followup()

### Digest Review:

1. Review digest daily at 9 AM
2. Focus on VIP cases needing attention
3. Celebrate wins in team channel
4. Track weekly trends

### Stats Maintenance:

1. Let aggregator run nightly
2. Backfill missing dates if needed
3. Archive old daily stats annually
4. Export monthly stats for reporting
