# Merchandising AI Guide

The Merchandising AI module adds intelligent product recommendations to recovery campaigns, increasing average order value through upsells, cross-sells, and bundle offers.

## Overview

### Features

1. **Product Catalog Sync** - Nightly sync from Shopify/WooCommerce
2. **AI Embeddings** - OpenAI embeddings for product similarity
3. **Recommendation Engine** - Context-aware product suggestions
4. **Bundle Creator** - Dynamic bundle offers with discount codes
5. **Performance Tracking** - Measure incremental revenue from recommendations

### Impact

- **+15-25%** average order value on recovered carts
- **+8-12%** click-through rate on emails with recommendations
- **+3-5%** overall recovery rate improvement

## Quick Start

### 1. Run Migration

```bash
psql -f supabase/migrations/011_merchandising_ai.sql
```

### 2. Configure OpenAI

Add API key to n8n credentials:
- Name: `OpenAI API Key`
- Type: HTTP Header Auth
- Header: `Authorization`
- Value: `Bearer sk-...`

### 3. Configure Platform Integration

Add Shopify/WooCommerce credentials:

**Shopify:**
```json
{
  "platform": "shopify",
  "store_url": "https://your-store.myshopify.com",
  "access_token": "shpat_..."
}
```

**WooCommerce:**
```json
{
  "platform": "woocommerce",
  "store_url": "https://your-store.com",
  "api_key": "ck_...",
  "api_secret": "cs_..."
}
```

### 4. Initial Product Sync

Trigger manual sync:

```bash
POST /webhook/rre/products/sync
Content-Type: application/json

{
  "merchant_id": "your-merchant-uuid"
}
```

## Product Sync (RRE-90)

### Automatic Sync

Runs nightly at 3 AM. Syncs all products from connected platforms.

### Product Data Captured

| Field | Shopify Source | WooCommerce Source |
|-------|----------------|-------------------|
| `external_id` | `product.id` | `product.id` |
| `title` | `product.title` | `product.name` |
| `description` | `product.body_html` | `product.description` |
| `price` | `variant.price` | `product.price` |
| `inventory` | `variant.inventory_quantity` | `product.stock_quantity` |
| `image_url` | `product.image.src` | `product.images[0].src` |
| `product_type` | `product.product_type` | `product.categories[0].name` |
| `tags` | `product.tags` | `product.tags` |

### Sync Status

Check sync status:

```bash
GET /webhook/rre/products/sync-status/{merchant_id}
```

Response:
```json
{
  "last_sync": "2024-01-15T03:00:00Z",
  "products_synced": 1250,
  "products_created": 5,
  "products_updated": 12,
  "errors": 0
}
```

## AI Embeddings (RRE-91)

### How It Works

1. Product text is prepared (title + description + attributes)
2. OpenAI `text-embedding-3-small` generates 1536-dim vector
3. Vectors stored in PostgreSQL with pgvector
4. Cosine similarity used for product matching

### Embedding Text Format

```
Title. Description (first 500 chars). Category: X. Brand: Y.
Path: A > B > C. Tags: tag1, tag2. Collections: col1. Price: €X
```

### Triggering Embedding Generation

After product sync:

```bash
POST /webhook/rre/embeddings/generate
Content-Type: application/json

{
  "merchant_id": "uuid",
  "trigger": "manual"
}
```

### Vector Search

Find similar products:

```sql
SELECT * FROM find_similar_products(
  'merchant-uuid',
  'product-uuid',
  5,           -- limit
  false        -- exclude same product type
);
```

## Recommendation Engine (RRE-92)

### Generating Recommendations

```bash
POST /webhook/rre/recommendations/generate
Content-Type: application/json

{
  "merchant_id": "uuid",
  "case_id": "uuid"
}
```

Response:
```json
{
  "success": true,
  "recommendation_id": "uuid",
  "recommendations_count": 3,
  "recommendations": [
    {
      "product_id": "uuid",
      "title": "Matching Belt",
      "price": 49.99,
      "image_url": "https://...",
      "recommendation_type": "cross_sell",
      "reasoning": "Frequently bought with items in your cart",
      "confidence": 0.85,
      "suggested_discount": 10
    }
  ]
}
```

### Recommendation Types

| Type | Description | When Used |
|------|-------------|-----------|
| `frequently_bought` | Customers often buy together | Historical co-purchase data |
| `upsell` | Higher-priced alternative | Similar product, higher price |
| `cross_sell` | Complementary product | Different category, related |
| `accessory` | Goes with main product | Product relationships |
| `alternative` | Different option | Similar embedding, different product |

### AI Enhancement

Recommendations are enhanced with GPT-5-mini to generate compelling copy:

```
Customer has these items in cart: ["Blue T-Shirt", "Black Jeans"]
Cart total: €89.99

Recommended additions: [Leather Belt, White Sneakers, Watch]

Generate a short, compelling reason for each recommendation.
```

## Bundle Creator (RRE-93)

### Creating a Bundle

```bash
POST /webhook/rre/bundles/create
Content-Type: application/json

{
  "merchant_id": "uuid",
  "case_id": "uuid",
  "recommendation_id": "uuid",
  "sync_to_platform": true  -- Create discount in Shopify
}
```

Response:
```json
{
  "success": true,
  "bundle_offer": {
    "bundle_name": "Complete Your Order Bundle",
    "products": [
      {"title": "Leather Belt", "price": 49.99},
      {"title": "White Sneakers", "price": 89.99}
    ],
    "original_total": 229.97,
    "bundle_price": 195.47,
    "savings": 34.50,
    "savings_percent": 15,
    "discount_code": "BUNDLE-A1B2C3D4",
    "valid_until": "2024-01-17T10:00:00Z"
  }
}
```

### Bundle Pricing Logic

```javascript
// Base discount
let discountPercent = 10;

// More products = higher discount
if (products.length >= 2) discountPercent = 15;
if (products.length >= 3) discountPercent = 20;

// High value carts get extra
if (combinedTotal > 200) discountPercent += 5;

// Cap at merchant max
discountPercent = Math.min(discountPercent, maxDiscount);
```

### Shopify Discount Sync

When `sync_to_platform: true`:

1. Creates Price Rule in Shopify
2. Generates discount code
3. Sets usage limit to 1
4. Sets expiration (48 hours default)
5. Stores external ID for tracking

## Product Relationships

### Building Relationships

Relationships are built from:

1. **Historical Co-Purchases** - Analyzed from order data
2. **AI Similarity** - Products with similar embeddings
3. **Manual Configuration** - Merchant-defined relationships

### Relationship Types

| Type | Description | Confidence Source |
|------|-------------|-------------------|
| `frequently_bought` | Bought together often | Order analysis |
| `upsell` | Premium alternative | Manual + AI |
| `cross_sell` | Complementary | AI embeddings |
| `accessory` | Goes with | Manual |
| `alternative` | Different option | AI embeddings |

### Adding Manual Relationships

```sql
INSERT INTO product_relationships (
  merchant_id,
  source_product_id,
  target_product_id,
  relationship_type,
  confidence_score,
  is_ai_generated,
  source
) VALUES (
  'merchant-uuid',
  'product-1-uuid',
  'product-2-uuid',
  'accessory',
  0.9,
  FALSE,
  'manual'
);
```

## Email Integration

### Adding Recommendations to Emails

Template variables:
```html
{{#recommendations}}
<div class="product-card">
  <img src="{{image_url}}" alt="{{title}}">
  <h3>{{title}}</h3>
  <p>{{reasoning}}</p>
  <span class="price">€{{price}}</span>
  {{#discount}}
  <span class="badge">Save {{suggested_discount}}%</span>
  {{/discount}}
</div>
{{/recommendations}}

{{#bundle_offer}}
<div class="bundle-offer">
  <h2>{{bundle_name}}</h2>
  <p>Get everything for <strong>€{{bundle_price}}</strong>
     (Save €{{savings}}!)</p>
  <code>{{discount_code}}</code>
</div>
{{/bundle_offer}}
```

## Performance Tracking

### Metrics Captured

| Metric | Description |
|--------|-------------|
| `recommendation_shown` | Email with recommendations sent |
| `products_viewed` | Customer viewed recommended product |
| `products_added_to_cart` | Customer added to cart |
| `products_purchased` | Customer bought |
| `incremental_revenue` | Revenue from recommendations |

### Stats API

```bash
GET /webhook/rre/merchandising/stats/{merchant_id}
```

Response:
```json
{
  "product_catalog": {
    "total_products": 1250,
    "with_embeddings": 1200,
    "in_stock": 980
  },
  "relationships": {
    "total": 3500,
    "frequently_bought": 1200,
    "upsells": 800,
    "cross_sells": 1500
  },
  "recommendations": {
    "total_generated": 500,
    "shown": 450,
    "converted": 67,
    "conversion_rate": 14.9,
    "total_incremental_revenue": 4520.50
  },
  "top_recommended_products": [
    {"title": "Leather Belt", "times_recommended": 150, "times_converted": 28}
  ]
}
```

## Database Schema

### product_catalog

```sql
CREATE TABLE product_catalog (
    id UUID PRIMARY KEY,
    merchant_id UUID REFERENCES merchants(id),
    external_id VARCHAR(100),
    title VARCHAR(500),
    description TEXT,
    product_type VARCHAR(200),
    price DECIMAL(12, 2),
    inventory_quantity INTEGER,
    image_url TEXT,

    -- AI/ML
    embedding vector(1536),
    embedding_text TEXT,

    -- Performance
    total_sold INTEGER DEFAULT 0,
    total_revenue DECIMAL(12, 2) DEFAULT 0,

    -- Sync
    source VARCHAR(50),
    last_synced_at TIMESTAMPTZ,
    status VARCHAR(50) DEFAULT 'active'
);
```

### upsell_recommendations

```sql
CREATE TABLE upsell_recommendations (
    id UUID PRIMARY KEY,
    merchant_id UUID REFERENCES merchants(id),
    case_id UUID REFERENCES recovery_cases(id),

    original_cart_items JSONB,
    original_cart_total DECIMAL(12, 2),

    recommendations JSONB,
    bundle_offer JSONB,

    -- AI metadata
    ai_model VARCHAR(100),
    ai_reasoning TEXT,

    -- Performance
    recommendation_shown BOOLEAN DEFAULT FALSE,
    products_viewed JSONB DEFAULT '[]',
    products_purchased JSONB DEFAULT '[]',
    incremental_revenue DECIMAL(12, 2),

    status VARCHAR(50) DEFAULT 'pending'
);
```

## Troubleshooting

### Products not syncing

1. Check platform credentials
2. Verify store URL format
3. Check n8n workflow logs
4. Test API access manually

### Embeddings not generating

1. Verify OpenAI API key
2. Check API quota/limits
3. Review product text quality
4. Check for rate limiting

### Poor recommendations

1. Ensure sufficient product catalog size (100+ products)
2. Verify product descriptions are meaningful
3. Check relationship data exists
4. Tune confidence thresholds

### Bundle codes not working

1. Verify Shopify sync succeeded
2. Check discount rules in Shopify admin
3. Verify code hasn't expired
4. Check usage limits

## Best Practices

### Product Data Quality

1. **Descriptive titles** - Include key attributes
2. **Rich descriptions** - At least 50 words
3. **Accurate categories** - Proper product types
4. **Quality images** - High-res product photos

### Recommendation Strategy

1. **Start conservative** - 2-3 recommendations max
2. **Match price range** - Don't recommend €200 item on €50 cart
3. **Variety matters** - Mix recommendation types
4. **Test and iterate** - Monitor conversion by type

### Bundle Optimization

1. **Complementary products** - Obvious pairings work best
2. **Clear savings** - Show original vs bundle price
3. **Urgency** - 48-hour expiration creates action
4. **Simple redemption** - Single code, auto-apply if possible
