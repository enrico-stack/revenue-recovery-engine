# Phase 2: Multi-Channel + Payments Setup Guide

## Overview

Phase 2 adds:
- Stripe payment failure recovery
- SMS channel via Twilio
- Discount code management with platform sync
- Payment-specific recovery sequences

## Prerequisites

- Phase 1 completed and working
- Stripe account (for payment failure recovery)
- Twilio account (for SMS)

---

## Step 1: Database Migration

Run the Phase 2 migration in Supabase SQL Editor:

```sql
-- Run: supabase/migrations/004_phase2_payment_recovery.sql
```

This adds:
- Payment-specific columns to customers and recovery_cases
- `get_payment_failure_cases()` function
- `create_payment_recovery_case()` function
- `mark_payment_recovered()` function
- `v_payment_failure_summary` view

---

## Step 2: New Credentials

### Stripe API
- **Type**: HTTP Header Auth
- **Name**: `Stripe API Key`
- **Header Name**: `Authorization`
- **Header Value**: `Bearer sk_live_xxx` (or `sk_test_xxx` for testing)

### Twilio API
- **Type**: Twilio
- **Name**: `Twilio API`
- **Account SID**: Your Twilio Account SID
- **Auth Token**: Your Twilio Auth Token

### Shopify Admin API (for discount sync)
- **Type**: HTTP Header Auth
- **Name**: `Shopify Admin API`
- **Header Name**: `X-Shopify-Access-Token`
- **Header Value**: Your Shopify Admin API access token

---

## Step 3: Environment Variables

Add these to your n8n environment:

```env
# Stripe
STRIPE_WEBHOOK_SECRET=whsec_xxx
STRIPE_CUSTOMER_PORTAL_ID=bpc_xxx  # Optional: Stripe Customer Portal config ID

# Twilio
TWILIO_PHONE_NUMBER=+1234567890

# Shopify (for discount sync)
SHOPIFY_STORE_DOMAIN=mystore.myshopify.com
```

---

## Step 4: Import Phase 2 Workflows

Import these workflows and update credential IDs:

1. `RRE-03-Stripe-Payment-Trigger.json`
2. `RRE-22-Sequence-Payment-Failure.json`
3. `RRE-31-Channel-SMS.json`
4. `RRE-41-Discount-Manager.json`

### Credential ID Placeholders to Replace:

| Placeholder | Credential |
|-------------|------------|
| `STRIPE_API_KEY_ID` | Stripe API Key |
| `TWILIO_CREDENTIALS_ID` | Twilio API |
| `SHOPIFY_ADMIN_API_ID` | Shopify Admin API |

---

## Step 5: Configure Stripe Webhooks

1. Go to Stripe Dashboard > Developers > Webhooks
2. Add endpoint: `{your-n8n-url}/webhook/stripe-webhook`
3. Select events:
   - `payment_intent.payment_failed`
   - `invoice.payment_failed`
   - `charge.failed`
   - `payment_intent.succeeded` (for tracking recovery)
4. Copy the signing secret to `STRIPE_WEBHOOK_SECRET`

---

## Step 6: Update Standard Sequence

The standard sequence (RRE-20) now supports SMS. Update the workflow connections:

In `RRE-20-Sequence-Standard-Cart.json`, connect the SMS output from "Route by Action" to call the SMS channel:

```javascript
// Add this to the "Route by Action" SMS output
{
  "method": "POST",
  "url": "{{ $env.N8N_WEBHOOK_BASE_URL }}/webhook/send-recovery-sms",
  // ... rest of SMS payload
}
```

---

## Step 7: Activate Workflows

Activate in this order:
1. RRE-31-Channel-SMS
2. RRE-41-Discount-Manager
3. RRE-22-Sequence-Payment-Failure
4. RRE-03-Stripe-Payment-Trigger

---

## Testing

### Test 1: SMS Channel

```bash
curl -X POST https://your-n8n.com/webhook/send-recovery-sms \
  -H "Authorization: Bearer your-auth-key" \
  -H "Content-Type: application/json" \
  -d '{
    "case_id": "test-case-id",
    "customer_id": "test-customer-id",
    "customer_phone": "+1234567890",
    "customer_name": "Test",
    "template_type": "cart_reminder",
    "cart_value": 99.99,
    "abandoned_url": "https://yourstore.com/checkout",
    "discount_code": "SAVE10",
    "discount_percent": 10
  }'
```

### Test 2: Discount Manager

```bash
curl -X POST https://your-n8n.com/webhook/create-discount \
  -H "Authorization: Bearer your-auth-key" \
  -H "Content-Type: application/json" \
  -d '{
    "case_id": "test-case-id",
    "discount_percent": 15,
    "valid_days": 7,
    "sync_shopify": true,
    "sync_woocommerce": true
  }'
```

### Test 3: Stripe Webhook (use Stripe CLI)

```bash
stripe trigger payment_intent.payment_failed
```

---

## Payment Failure Recovery Flow

```
Stripe Event → Verify Signature → Extract Details → Is Recoverable?
                                                          │
                                    ┌─────────────────────┴─────────────────────┐
                                    │                                           │
                                   YES                                          NO
                                    │                                           │
                              Get Customer                               Log & Skip
                                    │
                              Call Orchestrator
                                    │
                              Create Case (payment_failure type)
                                    │
                              Immediate Email → Schedule SMS (24h)
                                    │
                              Standard Sequence handles remaining steps
```

---

## SMS Rate Limits

To prevent spam:
- Max 2 SMS per customer per 24 hours
- Min 6 hours between SMS to same customer

Adjust in `RRE-31-Channel-SMS.json` → "Check Contact Allowed" node.

---

## Discount Code Sync

The Discount Manager syncs codes to both platforms:

**Shopify:**
1. Creates a Price Rule
2. Creates a Discount Code linked to the rule

**WooCommerce:**
1. Creates a Coupon directly

Codes follow the format: `RR` + timestamp (base36) + random
Example: `RRLQ3X5M7K2P`

---

## Monitoring Payment Recovery

### SQL Queries

```sql
-- Today's payment failures
SELECT * FROM v_payment_failure_summary WHERE failure_date = CURRENT_DATE;

-- Active payment recovery cases
SELECT * FROM v_active_recovery_cases WHERE case_type = 'payment_failure';

-- Subscription failures at risk
SELECT c.email, rc.cart_value, rc.payment_failure_code
FROM recovery_cases rc
JOIN customers c ON c.id = rc.customer_id
WHERE rc.is_subscription_failure = true
  AND rc.status = 'active';
```

---

## Troubleshooting

### Stripe webhooks not receiving
1. Check endpoint URL is publicly accessible
2. Verify webhook signing secret matches
3. Check Stripe Dashboard > Webhooks > Recent Events for failures

### SMS not sending
1. Verify Twilio phone number has SMS capability
2. Check phone numbers are in E.164 format (+1234567890)
3. Review Twilio console for error messages

### Discounts not syncing to Shopify
1. Verify Admin API credentials have `write_price_rules` scope
2. Check Shopify API version compatibility (currently 2024-01)
3. Review n8n execution logs for API errors
