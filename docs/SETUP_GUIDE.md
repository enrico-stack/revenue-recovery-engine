# Revenue Recovery Engine - Setup Guide

## Overview

This guide walks you through setting up the Revenue Recovery Engine, a unified system for recovering abandoned carts, failed payments, and re-engaging customers across Shopify and WooCommerce.

## Prerequisites

- n8n instance (self-hosted or cloud)
- Supabase account
- Shopify store (optional)
- WooCommerce store (optional)
- Resend account (for email)
- Twilio account (for SMS/WhatsApp - Phase 2)

---

## Phase 1 Setup (Foundation)

### Step 1: Supabase Database Setup

1. **Create a new Supabase project** or use an existing one

2. **Run the migrations** in order:
   ```
   supabase/migrations/001_create_core_tables.sql
   supabase/migrations/002_create_functions.sql
   supabase/migrations/003_create_rls_policies.sql
   ```

   You can run these in the Supabase SQL Editor (Dashboard > SQL Editor > New Query)

3. **Get your connection credentials**:
   - Go to Settings > Database
   - Copy the connection string (or individual host, port, database, user, password)
   - Copy the service_role key from Settings > API (for n8n)

### Step 2: n8n Credentials Setup

Create the following credentials in n8n (Settings > Credentials):

#### 1. Supabase PostgreSQL
- **Type**: PostgreSQL
- **Name**: `Supabase PostgreSQL`
- **Host**: `db.{project-ref}.supabase.co`
- **Database**: `postgres`
- **User**: `postgres`
- **Password**: Your database password
- **Port**: `5432`
- **SSL**: Enable

#### 2. n8n Internal Auth
- **Type**: HTTP Header Auth
- **Name**: `n8n Internal Auth`
- **Header Name**: `Authorization`
- **Header Value**: `Bearer {your-secret-key}` (generate a secure random string)

#### 3. Resend API Key
- **Type**: HTTP Header Auth
- **Name**: `Resend API Key`
- **Header Name**: `Authorization`
- **Header Value**: `Bearer {your-resend-api-key}`

#### 4. Shopify API (if using Shopify)
- **Type**: Shopify API
- **Name**: `Shopify API`
- Configure with your Shopify store credentials

#### 5. WooCommerce API (if using WooCommerce)
- **Type**: WooCommerce API
- **Name**: `WooCommerce API`
- Configure with your WooCommerce store credentials

### Step 3: Environment Variables

Set these environment variables in n8n:

```env
N8N_WEBHOOK_BASE_URL=https://your-n8n-instance.com
EMAIL_FROM_ADDRESS=Your Store <noreply@yourstore.com>
SHOPIFY_WEBHOOK_SECRET=your-shopify-webhook-verification-secret
```

### Step 4: Import Workflows

Import the workflows in this order:

1. `RRE-11-Customer-Lookup.json`
2. `RRE-10-Central-Orchestrator.json`
3. `RRE-30-Channel-Email.json`
4. `RRE-20-Sequence-Standard-Cart.json`
5. `RRE-01-Shopify-Cart-Trigger.json` (if using Shopify)
6. `RRE-02-WooCommerce-Cart-Trigger.json` (if using WooCommerce)
7. `RRE-40-Conversion-Tracker.json`

**Important**: After importing, update the credential references in each workflow to use your created credentials.

### Step 5: Configure Webhooks

#### Shopify Webhooks
1. Go to Shopify Admin > Settings > Notifications > Webhooks
2. Create the following webhooks:

| Event | URL |
|-------|-----|
| Checkout creation | `{n8n-url}/webhook/shopify-checkout` |
| Order creation | `{n8n-url}/webhook/shopify-order-created` |

#### WooCommerce Webhooks
1. Go to WooCommerce > Settings > Advanced > Webhooks
2. Create the following webhooks:

| Event | URL | Auth Header |
|-------|-----|-------------|
| Order created | `{n8n-url}/webhook/woocommerce-order-created` | Your internal auth token |

For cart tracking in WooCommerce, you'll need a plugin like:
- WooCommerce Cart Abandonment Recovery
- Or a custom integration that sends cart data to `{n8n-url}/webhook/woocommerce-cart`

### Step 6: Activate Workflows

Activate workflows in this order:
1. RRE-11-Customer-Lookup
2. RRE-30-Channel-Email
3. RRE-10-Central-Orchestrator
4. RRE-40-Conversion-Tracker
5. RRE-20-Sequence-Standard-Cart
6. RRE-01-Shopify-Cart-Trigger (if applicable)
7. RRE-02-WooCommerce-Cart-Trigger (if applicable)

---

## Testing

### Test 1: Customer Lookup
```bash
curl -X POST https://your-n8n.com/webhook/customer-lookup \
  -H "Authorization: Bearer your-auth-key" \
  -H "Content-Type: application/json" \
  -d '{"email": "test@example.com", "first_name": "Test", "last_name": "User"}'
```

Expected: Returns customer_id and creates/finds customer record.

### Test 2: Recovery Case Creation
```bash
curl -X POST https://your-n8n.com/webhook/recovery-orchestrator \
  -H "Authorization: Bearer your-auth-key" \
  -H "Content-Type: application/json" \
  -d '{
    "event_type": "abandoned_cart",
    "source_platform": "shopify",
    "source_event_id": "test-cart-123",
    "email": "test@example.com",
    "cart_value": 99.99,
    "cart_data": {"items": [{"title": "Test Product", "price": 99.99, "quantity": 1}]},
    "abandoned_url": "https://yourstore.com/checkout/test"
  }'
```

Expected: Creates recovery case and returns case_id.

### Test 3: Email Sending
```bash
curl -X POST https://your-n8n.com/webhook/send-recovery-email \
  -H "Authorization: Bearer your-auth-key" \
  -H "Content-Type: application/json" \
  -d '{
    "case_id": "your-test-case-id",
    "customer_id": "your-test-customer-id",
    "customer_email": "test@example.com",
    "customer_name": "Test User",
    "template_type": "reminder_1",
    "cart_value": 99.99,
    "cart_items": [{"title": "Test Product", "price": 99.99, "quantity": 1}],
    "abandoned_url": "https://yourstore.com/checkout/test",
    "discount_code": "SAVE5",
    "discount_percent": 5
  }'
```

Expected: Sends email and records touchpoint.

---

## Customization

### Email Templates
Edit the `Build Email Content` node in `RRE-30-Channel-Email.json` to customize:
- Subject lines
- Email body content
- Color scheme (modify CSS)
- Footer links

### Recovery Sequences
Edit the `Determine Action` node in `RRE-20-Sequence-Standard-Cart.json` to customize:
- Timing between steps
- Discount percentages
- Which channels to use at each step

### Scoring Algorithm
Edit the `calculate_recovery_score` function in `002_create_functions.sql` to adjust:
- Tier bonuses
- Cart value thresholds
- Repeat customer bonuses

---

## Monitoring

### Check Active Cases
```sql
SELECT * FROM public.v_active_recovery_cases;
```

### Today's Stats
```sql
SELECT * FROM public.v_today_stats;
```

### Customer Recovery History
```sql
SELECT * FROM public.v_customer_recovery_history
WHERE total_cases > 0
ORDER BY total_recovered_value DESC;
```

---

## Troubleshooting

### Emails not sending
1. Check Resend API key is valid
2. Verify sender email is verified in Resend
3. Check `should_contact_customer` isn't blocking (rate limits)

### Webhooks not receiving
1. Verify n8n is publicly accessible
2. Check webhook URLs are correct
3. For Shopify, verify HMAC signature secret

### Cases not progressing
1. Verify `RRE-20-Sequence-Standard-Cart` is activated
2. Check `next_action_at` timestamps in database
3. Review n8n execution logs for errors

---

## Phase 2+ Features

The following features are placeholder in the current implementation:
- SMS channel (requires Twilio setup)
- WhatsApp channel (requires Twilio setup)
- Slack VIP alerts
- Payment failure recovery flow
- AI chatbot integration

See the implementation plan for details on adding these features.
