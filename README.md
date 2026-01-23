# Revenue Recovery Engine (RRE)

> AI-powered cart abandonment recovery system with intelligent sequencing, multi-channel outreach, and advanced identity matching.

## Overview

The Revenue Recovery Engine is a complete solution for recovering abandoned shopping carts through intelligent, personalized outreach. It combines AI-driven decision making with multi-channel communication to maximize recovery rates while maintaining customer satisfaction.

**Current Version:** 2.0
**Total Workflows:** 35 n8n workflows
**Channels:** Email, SMS, WhatsApp
**Platforms:** Shopify, WooCommerce

## Key Features

### Core Recovery Engine
- **AI Scoring Engine** - GPT-5-mini powered analysis of recovery potential (0-100 score)
- **Smart Sequencing** - Adaptive touchpoint timing based on customer behavior
- **Multi-Channel Outreach** - Email, SMS, WhatsApp with channel preference learning
- **Dynamic Discounts** - Escalating offers based on cart value and customer history

### Phase 1: Merchant Control Panel
- **Recovery Mode Toggle** - Aggressive, Balanced, or Margin-focused strategies
- **Template Editor** - Customize messages with variable substitution
- **Discount Rules** - Configurable discount ladder with conditions
- **Live Feed** - Real-time recovery event stream

### Phase 2: Identity Layer (+20-30% match rate)
- **Soft Identity Matching** - Cookie-based visitor identification
- **Email Link Tracking** - Identify visitors from email clicks
- **URL Parameter Capture** - k_id, utm_email, contact_id tracking
- **Cross-Session Stitching** - Link anonymous sessions to customers

### Phase 3: Merchandising AI
- **Product Recommendations** - AI-generated upsell/cross-sell suggestions
- **Bundle Offers** - Dynamic bundle pricing with auto-generated discount codes
- **Similarity Search** - Vector embeddings for product relationships
- **Shopify/WooCommerce Sync** - Nightly catalog synchronization

### Phase 4: Compliance Module
- **GDPR Compliance** - Consent logging with full audit trail
- **Suppression Management** - Automatic handling of bounces, complaints, unsubscribes
- **Channel Opt-outs** - Per-channel consent tracking
- **Audit Reports** - IP/timestamp proof for regulatory requirements

## Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                        n8n Workflows                             │
├─────────────────────────────────────────────────────────────────┤
│  Ingestion     │  Processing    │  Channels     │  Support       │
│  RRE-01-03     │  RRE-10-13     │  RRE-30-32    │  RRE-40-42     │
├─────────────────────────────────────────────────────────────────┤
│  Sequences     │  Merchant      │  Identity     │  Merchandising │
│  RRE-20-21     │  RRE-70-73     │  RRE-80-82    │  RRE-90-93     │
├─────────────────────────────────────────────────────────────────┤
│  Compliance                                                      │
│  RRE-97-99                                                       │
└─────────────────────────────────────────────────────────────────┘
                              │
                              ▼
┌─────────────────────────────────────────────────────────────────┐
│                      Supabase PostgreSQL                         │
├─────────────────────────────────────────────────────────────────┤
│  Core Tables          │  Identity         │  Merchandising      │
│  - merchants          │  - soft_identities │  - product_catalog  │
│  - customers          │  - identity_signals│  - product_rels     │
│  - recovery_cases     │  - email_tracking  │  - upsell_recs      │
│  - touchpoint_log     │                    │  - discount_codes   │
├─────────────────────────────────────────────────────────────────┤
│  Merchant Control     │  Compliance                              │
│  - merchant_settings  │  - consent_log                           │
│  - message_templates  │  - suppression_list                      │
│  - discount_rules     │                                          │
│  - recovery_feed      │                                          │
└─────────────────────────────────────────────────────────────────┘
```

## Workflow Reference

### Ingestion Layer (RRE-01 to RRE-03)
| ID | Name | Trigger | Purpose |
|----|------|---------|---------|
| RRE-01 | Shopify Cart Webhook | Webhook | Capture Shopify abandoned checkouts |
| RRE-02 | WooCommerce Cart Webhook | Webhook | Capture WooCommerce abandoned carts |
| RRE-03 | Manual Cart Import | Webhook | API for manual cart submission |

### Processing Layer (RRE-10 to RRE-13)
| ID | Name | Trigger | Purpose |
|----|------|---------|---------|
| RRE-10 | Case Creator | Event | Create recovery cases from carts |
| RRE-11 | Duplicate Checker | Event | Prevent duplicate cases |
| RRE-12 | AI Scoring Engine | Event | GPT-5-mini recovery scoring |
| RRE-13 | Priority Router | Event | Route cases by score/value |

### Sequence Layer (RRE-20 to RRE-21)
| ID | Name | Trigger | Purpose |
|----|------|---------|---------|
| RRE-20 | Standard Cart Sequence | Schedule | 3-touchpoint recovery flow |
| RRE-21 | VIP Cart Sequence | Schedule | Premium customer flow |

### Channel Layer (RRE-30 to RRE-32)
| ID | Name | Trigger | Purpose |
|----|------|---------|---------|
| RRE-30 | Channel Email | Event | Send recovery emails (Resend) |
| RRE-31 | Channel SMS | Event | Send SMS messages (Twilio) |
| RRE-32 | Channel WhatsApp | Event | Send WhatsApp (Twilio) |

### Support Layer (RRE-40 to RRE-42)
| ID | Name | Trigger | Purpose |
|----|------|---------|---------|
| RRE-40 | Conversion Tracker | Webhook | Track order completions |
| RRE-41 | Analytics Aggregator | Schedule | Daily metrics calculation |
| RRE-42 | Alert Manager | Event | Slack notifications |

### Merchant Control (RRE-70 to RRE-73)
| ID | Name | Trigger | Purpose |
|----|------|---------|---------|
| RRE-70 | Settings API | Webhook | CRUD for merchant settings |
| RRE-71 | Template Manager | Webhook | Template CRUD + versioning |
| RRE-72 | Discount Rule Engine | Event | Evaluate discount conditions |
| RRE-73 | Recovery Feed Generator | Event | Write events to feed |

### Identity Layer (RRE-80 to RRE-82)
| ID | Name | Trigger | Purpose |
|----|------|---------|---------|
| RRE-80 | Identity Capture | Webhook | Receive signals from JS snippet |
| RRE-81 | Identity Matcher | Schedule | Match soft identities to customers |
| RRE-82 | Email Link Tracker | Webhook | Track email link clicks |

### Merchandising AI (RRE-90 to RRE-93)
| ID | Name | Trigger | Purpose |
|----|------|---------|---------|
| RRE-90 | Product Sync | Schedule | Nightly Shopify/WooCommerce sync |
| RRE-91 | Embedding Generator | Schedule | OpenAI embeddings for products |
| RRE-92 | Recommendation Engine | Webhook | Generate upsell suggestions |
| RRE-93 | Bundle Creator | Webhook | Create bundle discount codes |

### Compliance (RRE-97 to RRE-99)
| ID | Name | Trigger | Purpose |
|----|------|---------|---------|
| RRE-97 | Consent Logger | Webhook | Record consent with audit trail |
| RRE-98 | Suppression Manager | Webhook | Handle unsubscribes/complaints |
| RRE-99 | Compliance Handler | Webhook | Process Resend/Twilio events |

## Database Migrations

Run migrations in order:

```bash
# Core schema
psql -f supabase/migrations/001_core_schema.sql

# Additional features (in order)
psql -f supabase/migrations/008_compliance_module.sql
psql -f supabase/migrations/009_merchant_control_panel.sql
psql -f supabase/migrations/010_identity_layer.sql
psql -f supabase/migrations/011_merchandising_ai.sql
```

## Quick Start

### 1. Database Setup
```bash
# Apply all migrations to your Supabase project
supabase db push
```

### 2. n8n Workflow Import
```bash
# Import all workflows
for f in n8n-workflows/*.json; do
  n8n import:workflow --input="$f"
done
```

### 3. Identity Snippet Installation
Add to your store's theme:
```html
<script src="https://cdn.rre.io/identity.js" data-merchant="YOUR_MERCHANT_ID"></script>
```

### 4. Configure Integrations
- Set up Shopify/WooCommerce webhook endpoints
- Configure Resend API key for email
- Configure Twilio for SMS/WhatsApp
- Set up OpenAI API key for AI features

## Documentation

- [Merchant Control Panel Guide](docs/MERCHANT_CONTROL_PANEL.md)
- [Compliance Setup Guide](docs/COMPLIANCE_GUIDE.md)
- [Identity Layer Setup](docs/IDENTITY_LAYER_SETUP.md)
- [Merchandising AI Guide](docs/MERCHANDISING_AI.md)

## Performance Metrics

Target KPIs:
- **Recovery Rate:** 15-25% of abandoned carts
- **Identity Match Rate:** 70-80% of visitors
- **Email Open Rate:** 45-55%
- **Click-through Rate:** 8-12%
- **Compliance Rate:** 100% (zero violations)

## Support

For issues and feature requests, contact the product team or open a ticket in the internal tracker.

---

Built with n8n, Supabase, OpenAI, and Resend.
