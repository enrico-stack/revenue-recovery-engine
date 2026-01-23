# Merchant Control Panel Guide

The Merchant Control Panel gives merchants self-service control over their recovery campaigns without requiring developer intervention.

## Features Overview

### 1. Recovery Settings

Control the overall recovery strategy from the Settings page.

#### Recovery Modes

| Mode | Description | Best For |
|------|-------------|----------|
| **Aggressive** | Maximum touchpoints, higher discounts, faster timing | New stores, low margins acceptable |
| **Balanced** | Standard touchpoints, moderate discounts | Most merchants |
| **Margin-Focused** | Fewer touchpoints, minimal discounts | High-margin products |

#### Channel Toggles

Enable or disable each channel independently:
- **Email** - Always recommended
- **SMS** - Requires customer phone + consent
- **WhatsApp** - Premium channel for high-value carts

#### Discount Settings

- **Max Discount Percent** - Hard cap on discount offers (5-30%)
- **Discount Escalation** - Enable/disable escalating discounts per touchpoint

### 2. Message Templates

Customize recovery messages for each channel.

#### Available Variables

| Variable | Description | Example |
|----------|-------------|---------|
| `{{first_name}}` | Customer's first name | "John" |
| `{{cart_items}}` | Formatted list of cart items | "Blue T-Shirt, Black Jeans" |
| `{{cart_total}}` | Cart total with currency | "€89.99" |
| `{{discount_code}}` | Generated discount code | "SAVE10-ABC123" |
| `{{discount_percent}}` | Discount percentage | "10" |
| `{{cart_url}}` | Link to recover cart | "https://store.com/cart/..." |
| `{{shop_name}}` | Store name | "Fashion Store" |
| `{{unsubscribe_url}}` | Unsubscribe link | Required for compliance |

#### Template Types

1. **Email Templates**
   - Support HTML with inline CSS
   - Can include images and logos
   - Subject line is separate field

2. **SMS Templates**
   - Plain text only
   - Max 160 characters recommended
   - Short URLs auto-generated

3. **WhatsApp Templates**
   - Must be pre-approved by Meta
   - Limited formatting (bold, italic)
   - Can include buttons

#### Template Versioning

All template changes are versioned:
- Previous versions retained for 90 days
- Can rollback to any previous version
- A/B test different versions

### 3. Discount Rules

Configure conditional discounts based on cart and customer attributes.

#### Rule Structure

```json
{
  "name": "VIP High Cart Discount",
  "priority": 1,
  "conditions": {
    "cart_total_min": 100,
    "customer_segment": "vip",
    "touchpoint": 2
  },
  "action": {
    "discount_percent": 15,
    "discount_type": "percentage",
    "free_shipping": true
  }
}
```

#### Available Conditions

| Condition | Description |
|-----------|-------------|
| `cart_total_min` | Minimum cart value |
| `cart_total_max` | Maximum cart value |
| `customer_segment` | Customer type (new, returning, vip) |
| `touchpoint` | Touchpoint number (1, 2, 3) |
| `days_since_last_order` | Customer recency |
| `total_lifetime_value` | Customer LTV |
| `product_category` | Specific product in cart |

#### Rule Priority

Rules are evaluated in priority order (1 = highest). First matching rule is applied.

### 4. Live Recovery Feed

Real-time stream of recovery events.

#### Event Types

| Event | Icon | Description |
|-------|------|-------------|
| `cart_created` | Cart | New abandoned cart detected |
| `case_created` | Folder | Recovery case initiated |
| `message_sent` | Mail | Outreach sent (any channel) |
| `message_opened` | Eye | Email opened |
| `link_clicked` | Click | Recovery link clicked |
| `cart_recovered` | Check | Order completed |
| `identity_matched` | User | Anonymous visitor identified |

#### Filters

- **By Event Type** - Show only specific events
- **By Channel** - Email, SMS, WhatsApp
- **By Time** - Last hour, today, this week
- **By Value** - High-value carts only

## API Reference

### Settings API (RRE-70)

```bash
# Get settings
GET /webhook/rre/settings/{merchant_id}

# Update settings
PUT /webhook/rre/settings/{merchant_id}
Content-Type: application/json
{
  "recovery_mode": "balanced",
  "max_discount_percent": 15,
  "channels": {
    "email": true,
    "sms": true,
    "whatsapp": false
  }
}
```

### Template API (RRE-71)

```bash
# List templates
GET /webhook/rre/templates/{merchant_id}

# Get template
GET /webhook/rre/templates/{merchant_id}/{template_id}

# Create template
POST /webhook/rre/templates/{merchant_id}
Content-Type: application/json
{
  "name": "Recovery Email 1",
  "channel": "email",
  "subject": "You left something behind, {{first_name}}!",
  "content": "<html>...</html>",
  "touchpoint_number": 1
}

# Update template
PUT /webhook/rre/templates/{merchant_id}/{template_id}

# Get version history
GET /webhook/rre/templates/{merchant_id}/{template_id}/versions
```

### Discount Rules API (RRE-72)

```bash
# List rules
GET /webhook/rre/discount-rules/{merchant_id}

# Evaluate rules for a case
POST /webhook/rre/discount-rules/evaluate
Content-Type: application/json
{
  "merchant_id": "uuid",
  "case_id": "uuid",
  "touchpoint": 2
}
```

### Feed API (RRE-73)

```bash
# Get feed events
GET /webhook/rre/feed/{merchant_id}?limit=50&offset=0

# Get feed with filters
GET /webhook/rre/feed/{merchant_id}?event_type=cart_recovered&since=2024-01-01
```

## Database Schema

### merchant_settings

```sql
CREATE TABLE merchant_settings (
    id UUID PRIMARY KEY,
    merchant_id UUID REFERENCES merchants(id),
    recovery_mode VARCHAR(50) DEFAULT 'balanced',
    max_discount_percent INTEGER DEFAULT 15,
    channel_email_enabled BOOLEAN DEFAULT TRUE,
    channel_sms_enabled BOOLEAN DEFAULT FALSE,
    channel_whatsapp_enabled BOOLEAN DEFAULT FALSE,
    touchpoint_1_delay_hours INTEGER DEFAULT 1,
    touchpoint_2_delay_hours INTEGER DEFAULT 24,
    touchpoint_3_delay_hours INTEGER DEFAULT 72,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);
```

### message_templates

```sql
CREATE TABLE message_templates (
    id UUID PRIMARY KEY,
    merchant_id UUID REFERENCES merchants(id),
    name VARCHAR(200),
    channel VARCHAR(50),
    subject VARCHAR(500),
    content TEXT,
    touchpoint_number INTEGER,
    is_active BOOLEAN DEFAULT TRUE,
    version INTEGER DEFAULT 1,
    created_at TIMESTAMPTZ DEFAULT NOW()
);
```

### discount_rules

```sql
CREATE TABLE discount_rules (
    id UUID PRIMARY KEY,
    merchant_id UUID REFERENCES merchants(id),
    name VARCHAR(200),
    priority INTEGER DEFAULT 100,
    conditions JSONB,
    action JSONB,
    is_active BOOLEAN DEFAULT TRUE,
    created_at TIMESTAMPTZ DEFAULT NOW()
);
```

## Best Practices

### Template Design

1. **Keep it personal** - Use first name, reference specific products
2. **Mobile-first** - 60%+ of emails opened on mobile
3. **Clear CTA** - One primary action button
4. **Urgency without pressure** - "Your cart is waiting" not "BUY NOW!!!"

### Discount Strategy

1. **Start modest** - 5-10% on first touchpoint
2. **Escalate gradually** - Don't jump from 10% to 30%
3. **Protect margins** - Set max discount based on product margins
4. **VIP treatment** - Higher discounts for high-LTV customers

### Rule Configuration

1. **Order by specificity** - Most specific rules first
2. **Test thoroughly** - Use the rule simulator
3. **Monitor performance** - Check conversion by rule
4. **Iterate regularly** - Update based on data

## Troubleshooting

### Templates not applying

1. Check template is marked as `is_active = true`
2. Verify `touchpoint_number` matches sequence
3. Confirm channel is enabled in settings

### Discounts not generating

1. Verify discount rules exist and are active
2. Check rule conditions match case attributes
3. Confirm `max_discount_percent` is set appropriately

### Feed not updating

1. Check RRE-73 workflow is active
2. Verify database connection
3. Check for workflow errors in n8n
