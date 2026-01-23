# Compliance Setup Guide

This guide covers GDPR, TCPA, and general compliance requirements for the Revenue Recovery Engine.

## Overview

The RRE compliance module ensures all outreach is legally compliant:
- **Consent Tracking** - Full audit trail of customer consent
- **Suppression Management** - Automatic handling of opt-outs
- **Channel Compliance** - Per-channel consent verification
- **Audit Logging** - IP, timestamp, and consent text proof

## Compliance Checklist

### Before Launch

- [ ] Privacy policy updated with cart recovery disclosure
- [ ] Consent checkboxes added to checkout/signup forms
- [ ] Unsubscribe links in all email templates
- [ ] STOP keyword handling for SMS
- [ ] Suppression list imported (existing unsubscribes)
- [ ] Double opt-in configured (if required in jurisdiction)

### Ongoing

- [ ] Weekly suppression list review
- [ ] Monthly consent audit export
- [ ] Quarterly compliance policy review
- [ ] Annual GDPR data cleanup

## Consent Collection

### Email Consent

Add consent checkbox to checkout:

```html
<label>
  <input type="checkbox" name="email_consent" required>
  I agree to receive order updates and recovery reminders by email.
  <a href="/privacy-policy">Privacy Policy</a>
</label>
```

### SMS Consent

SMS requires explicit consent with specific language:

```html
<label>
  <input type="checkbox" name="sms_consent">
  I agree to receive text messages about my order.
  Message frequency varies. Message and data rates may apply.
  Reply STOP to unsubscribe.
</label>
```

### WhatsApp Consent

WhatsApp requires opt-in through the platform:

```html
<label>
  <input type="checkbox" name="whatsapp_consent">
  I agree to receive WhatsApp messages about my order.
</label>
```

## Recording Consent

### API Endpoint

```bash
POST /webhook/rre/consent/log
Content-Type: application/json

{
  "merchant_id": "uuid",
  "customer_id": "uuid",
  "channel": "email",
  "consent_type": "cart_recovery",
  "consent_given": true,
  "consent_text": "I agree to receive order updates and recovery reminders by email.",
  "consent_source": "checkout_form",
  "ip_address": "192.168.1.1",
  "user_agent": "Mozilla/5.0..."
}
```

### Response

```json
{
  "success": true,
  "consent_id": "uuid",
  "timestamp": "2024-01-15T10:30:00Z"
}
```

## Suppression List Management

### Automatic Suppression

The following events automatically add to suppression:

| Event | Source | Channel |
|-------|--------|---------|
| Hard bounce | Resend webhook | Email |
| Spam complaint | Resend webhook | Email |
| Unsubscribe click | Email link | Email |
| STOP reply | Twilio webhook | SMS |
| Unsubscribe | WhatsApp | WhatsApp |

### Manual Suppression

```bash
POST /webhook/rre/suppression/add
Content-Type: application/json

{
  "merchant_id": "uuid",
  "identifier": "customer@email.com",
  "identifier_type": "email",
  "reason": "manual_request",
  "channel": "all"
}
```

### Bulk Import

```bash
POST /webhook/rre/suppression/import
Content-Type: application/json

{
  "merchant_id": "uuid",
  "suppressions": [
    {"email": "user1@example.com", "reason": "legacy_unsubscribe"},
    {"email": "user2@example.com", "reason": "legacy_unsubscribe"}
  ]
}
```

## Compliance Check Flow

Before every message, RRE performs:

```sql
SELECT * FROM check_contact_compliance(
  customer_id,
  'email'  -- channel
);
```

Returns:
```json
{
  "can_contact": false,
  "reason": "hard_bounce",
  "suppressed_at": "2024-01-10T15:00:00Z"
}
```

If `can_contact = false`, the message is not sent.

## GDPR Requirements

### Right to Access

Export all data for a customer:

```bash
GET /webhook/rre/gdpr/export/{customer_id}
```

Returns:
- Consent records
- Message history
- Recovery cases
- Identity signals

### Right to Erasure

Delete all customer data:

```bash
DELETE /webhook/rre/gdpr/erase/{customer_id}
```

This will:
1. Delete all personal data
2. Anonymize analytics (keep aggregates)
3. Add to suppression list
4. Log deletion request

### Data Retention

Default retention periods:

| Data Type | Retention | Notes |
|-----------|-----------|-------|
| Consent logs | 7 years | Legal requirement |
| Message logs | 2 years | Performance analysis |
| Recovery cases | 1 year | After case closed |
| Identity signals | 90 days | If no match |

## TCPA Requirements (US SMS)

### Prior Express Written Consent

For marketing SMS, you must have:
1. Clear disclosure of message nature
2. Customer signature (checkbox counts)
3. Frequency disclosure
4. Opt-out instructions

### Required Disclosures

```
By providing your phone number, you consent to receive cart
recovery text messages from [Store Name]. Message frequency
varies. Message and data rates may apply. Reply STOP to
unsubscribe. Reply HELP for help.
```

### Time Restrictions

RRE automatically respects:
- No SMS between 9 PM - 8 AM local time
- Respects customer timezone if known

## Webhook Configuration

### Resend Webhooks

Configure in Resend dashboard:

```
Webhook URL: https://your-n8n.com/webhook/rre/compliance/events
Events:
  - email.bounced
  - email.complained
  - email.unsubscribed
```

### Twilio Webhooks

Configure in Twilio console:

```
SMS Webhook URL: https://your-n8n.com/webhook/rre/compliance/sms
WhatsApp Webhook URL: https://your-n8n.com/webhook/rre/compliance/whatsapp
```

## Database Schema

### consent_log

```sql
CREATE TABLE consent_log (
    id UUID PRIMARY KEY,
    merchant_id UUID REFERENCES merchants(id),
    customer_id UUID REFERENCES customers(id),
    channel VARCHAR(50) NOT NULL,
    consent_type VARCHAR(100) NOT NULL,
    consent_given BOOLEAN NOT NULL,
    consent_text TEXT,
    consent_source VARCHAR(100),
    ip_address INET,
    user_agent TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW()
);
```

### suppression_list

```sql
CREATE TABLE suppression_list (
    id UUID PRIMARY KEY,
    merchant_id UUID REFERENCES merchants(id),
    identifier VARCHAR(500) NOT NULL,
    identifier_type VARCHAR(50) NOT NULL,
    channel VARCHAR(50),
    reason VARCHAR(100) NOT NULL,
    source VARCHAR(100),
    original_event JSONB,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    UNIQUE(merchant_id, identifier, identifier_type, channel)
);
```

## Audit Reports

### Consent Report

```bash
GET /webhook/rre/compliance/audit/consent?merchant_id=uuid&from=2024-01-01&to=2024-01-31
```

### Suppression Report

```bash
GET /webhook/rre/compliance/audit/suppression?merchant_id=uuid&from=2024-01-01&to=2024-01-31
```

### Message Compliance Report

```bash
GET /webhook/rre/compliance/audit/messages?merchant_id=uuid&from=2024-01-01&to=2024-01-31
```

## Troubleshooting

### Messages not sending

1. Check `check_contact_compliance()` result
2. Verify consent exists for channel
3. Check suppression list for customer

### False suppressions

1. Check suppression reason
2. Verify webhook payload
3. Remove from suppression if error:

```sql
DELETE FROM suppression_list
WHERE identifier = 'email@example.com'
AND merchant_id = 'uuid';
```

### Missing consent records

1. Verify consent webhook is called
2. Check network logs for failures
3. Re-submit consent with current timestamp

## Legal Disclaimer

This guide provides technical implementation guidance. Always consult with legal counsel to ensure compliance with applicable laws in your jurisdiction. Requirements vary by country and region.
