# Identity Layer Setup Guide

The Identity Layer increases customer match rates by 20-30% through soft identity signals captured across sessions.

## Overview

Traditional cart recovery only works for logged-in customers. The Identity Layer extends recovery to anonymous visitors by:

1. **Cookie Tracking** - First-party 365-day cookie
2. **Email Capture** - Keystroke detection in email fields
3. **URL Parameters** - k_id, utm_email, contact_id tracking
4. **Email Link Clicks** - Identify from recovery email clicks
5. **Cross-Session Matching** - Link anonymous sessions to known customers

## Quick Start

### 1. Install the JavaScript Snippet

Add to your store's theme (before `</body>`):

```html
<script
  src="https://cdn.rre.io/identity.js"
  data-merchant="YOUR_MERCHANT_ID">
</script>
```

Or self-host from `/js/rre-identity.js`.

### 2. Configure n8n Endpoints

Update `CONFIG.endpoint` in the snippet to point to your n8n instance:

```javascript
endpoint: 'https://your-n8n.com/webhook/rre/identity/signal'
```

### 3. Run Database Migration

```bash
psql -f supabase/migrations/010_identity_layer.sql
```

## How It Works

### Signal Collection

```
┌─────────────────────────────────────────────────────────┐
│                    Customer Journey                      │
├─────────────────────────────────────────────────────────┤
│                                                          │
│  1. Visitor lands on site                               │
│     └── Cookie set (rre_id = abc123)                    │
│                                                          │
│  2. Visitor clicks email link with ?rre_id=xyz          │
│     └── URL param captured                               │
│                                                          │
│  3. Visitor starts typing email: "john@gm..."           │
│     └── Partial email captured (joh + gmail.com)        │
│                                                          │
│  4. Visitor submits form with email                     │
│     └── Full email captured, identity linked            │
│                                                          │
│  5. Customer matched! Recovery email sent.              │
│                                                          │
└─────────────────────────────────────────────────────────┘
```

### Matching Algorithm

The `match_soft_identity_to_customer()` function attempts matching in priority order:

| Method | Confidence | Description |
|--------|------------|-------------|
| `full_email_hash` | 99% | SHA-256 hash of full email |
| `url_contact_id` | 98% | Klaviyo/Mailchimp contact ID |
| `utm_email` | 95% | Email in URL parameter |
| `partial_email` | 85% | First 3 chars + domain |
| `cookie_history` | 80% | Previous session had match |
| `phone_last4` | 70% | Last 4 digits of phone |

## JavaScript API

### Automatic Capture

The snippet automatically captures:

```javascript
// Cookie set/read events
RREIdentity.sendSignal('cookie_set', cookieId);

// URL parameters (k_id, utm_email, contact_id, rre_id)
RREIdentity.sendSignal('url_param', value, { param_name: 'k_id' });

// Email field keystrokes (debounced)
RREIdentity.sendSignal('email_keystroke', 'joh', { domain: 'gmail.com' });

// Form submissions
RREIdentity.sendSignal('email_form_submit', 'john@gmail.com');

// Cart page views
RREIdentity.sendSignal('cart_view', 'cart_page');
```

### Manual Integration

For custom forms or SPAs:

```javascript
// Manually identify a customer
window.RREIdentity.identify('customer@email.com');

// Track cart view on custom cart page
window.RREIdentity.trackCartView();

// Get current identity info
const identity = window.RREIdentity.getIdentity();
// { cookieId: 'abc123', sessionId: 'xyz789', merchantId: 'merchant-uuid' }
```

## Email Link Tracking

### How It Works

1. Recovery email is prepared via RRE-82 webhook
2. All links get `?rre_id=unique-tracking-id` appended
3. When customer clicks, tracking ID recorded
4. Soft identity linked to known customer

### Preparing Email Links

```bash
POST /webhook/rre/email/prepare-links
Content-Type: application/json

{
  "merchant_id": "uuid",
  "customer_id": "uuid",
  "case_id": "uuid",
  "touchpoint": 1,
  "template_name": "recovery_email_1",
  "html_content": "<html>...your email with <a href='https://store.com'>links</a>...</html>"
}
```

Response:
```json
{
  "success": true,
  "html_content": "<html>...with <a href='https://store.com?rre_id=rre_abc123'>tracked links</a>...</html>",
  "links_tracked": 3
}
```

### Click Tracking Endpoint

When customer clicks a tracked link:

```
GET /webhook/rre/track/click/rre_abc123
```

RRE will:
1. Record the click
2. Capture identity signal
3. 302 redirect to original URL

## Open Pixel Tracking

Track email opens:

```html
<img src="https://n8n.com/webhook/rre/email/open-pixel/{touchpoint_log_id}"
     width="1" height="1" style="display:none;">
```

## Database Schema

### soft_identities

```sql
CREATE TABLE soft_identities (
    id UUID PRIMARY KEY,
    merchant_id UUID REFERENCES merchants(id),
    customer_id UUID,  -- NULL until matched

    -- Identity signals
    rre_cookie_id VARCHAR(100),
    partial_email VARCHAR(10),
    email_domain VARCHAR(200),
    full_email_hash VARCHAR(64),
    url_contact_id VARCHAR(200),
    utm_email VARCHAR(200),
    phone_last4 VARCHAR(4),
    browser_fingerprint VARCHAR(100),

    -- Engagement
    page_views INTEGER DEFAULT 0,
    cart_views INTEGER DEFAULT 0,

    -- Matching
    match_confidence INTEGER,
    match_method VARCHAR(50),
    matched_at TIMESTAMPTZ,

    first_seen_at TIMESTAMPTZ DEFAULT NOW(),
    last_seen_at TIMESTAMPTZ DEFAULT NOW()
);
```

### identity_signals

```sql
CREATE TABLE identity_signals (
    id UUID PRIMARY KEY,
    soft_identity_id UUID REFERENCES soft_identities(id),
    merchant_id UUID REFERENCES merchants(id),

    signal_type VARCHAR(50),  -- cookie_set, email_keystroke, url_param, etc.
    signal_value TEXT,

    page_url TEXT,
    page_title VARCHAR(500),
    session_id VARCHAR(100),

    ip_address INET,
    user_agent TEXT,

    created_at TIMESTAMPTZ DEFAULT NOW()
);
```

### email_link_tracking

```sql
CREATE TABLE email_link_tracking (
    id UUID PRIMARY KEY,
    merchant_id UUID REFERENCES merchants(id),
    customer_id UUID REFERENCES customers(id),
    case_id UUID REFERENCES recovery_cases(id),

    rre_link_id VARCHAR(100) UNIQUE,
    original_url TEXT,
    tracked_url TEXT,

    email_template VARCHAR(200),
    touchpoint_number INTEGER,

    clicked BOOLEAN DEFAULT FALSE,
    clicked_at TIMESTAMPTZ,
    click_ip INET,
    click_user_agent TEXT,

    email_sent_at TIMESTAMPTZ
);
```

## Privacy Considerations

### Data Minimization

- Only first 3 characters of email username stored
- Full emails are SHA-256 hashed
- IP addresses retained for 90 days only
- No third-party tracking

### Cookie Policy

Update your cookie policy to include:

```
We use a first-party cookie (_rre_id) to improve your shopping
experience, including recovering abandoned carts. This cookie
is stored for 365 days and contains only a random identifier.
```

### GDPR Compliance

- Identity signals are deleted after 90 days if no match
- Customer can request deletion via GDPR endpoint
- All data linked to consent records

## Monitoring

### Identity Stats API

```bash
GET /webhook/rre/identity/stats/{merchant_id}
```

Response:
```json
{
  "total_visitors": 10000,
  "identified": 7500,
  "identification_rate": 75.0,
  "sources": {
    "email_link_click": 3600,
    "email_form": 2400,
    "url_params": 1200,
    "cookie_history": 300
  },
  "unmatched_with_signals": 1500
}
```

### Dashboard Metrics

The Results page shows:
- Total visitors vs identified
- Identification rate trend
- Source breakdown (pie chart)
- Match confidence distribution

## Troubleshooting

### Snippet not loading

1. Check browser console for errors
2. Verify `data-merchant` attribute is set
3. Check Content Security Policy allows script

### Signals not recording

1. Check n8n webhook is accessible
2. Verify CORS headers on webhook
3. Check browser network tab for failed requests

### Low match rates

1. Verify email fields have correct selectors
2. Check URL parameters are being passed
3. Review partial email capture logs

### False matches

1. Check match confidence thresholds
2. Review matching algorithm logs
3. Increase required confidence score

## Configuration Options

Modify in `rre-identity.js`:

```javascript
const CONFIG = {
    version: '1.0.0',
    cookieName: '_rre_id',
    cookieDays: 365,
    endpoint: 'https://api.rre.io/v1/identity/signal',
    debounceMs: 500,  // Keystroke debounce
    urlParams: ['k_id', 'contact_id', 'rre_id', 'utm_email', 'email'],
    emailInputSelectors: [
        'input[type="email"]',
        'input[name="email"]',
        // Add custom selectors for your forms
    ],
    debug: false  // Set true for console logging
};
```
