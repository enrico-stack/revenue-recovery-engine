-- =====================================================
-- RRE Phase 3: Merchandising AI Module
-- Migration: 011_merchandising_ai.sql
--
-- Enables AI-powered product recommendations:
-- - Product catalog with embeddings for similarity
-- - Product relationships (frequently bought together)
-- - AI-generated upsell recommendations per case
-- =====================================================

-- Enable vector extension for embeddings (if not already enabled)
CREATE EXTENSION IF NOT EXISTS vector;

-- =====================================================
-- Table: product_catalog
-- Cached products from Shopify/WooCommerce with embeddings
-- =====================================================
CREATE TABLE IF NOT EXISTS product_catalog (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    merchant_id UUID NOT NULL REFERENCES merchants(id) ON DELETE CASCADE,

    -- Product identifiers
    external_id VARCHAR(100) NOT NULL,           -- Shopify/WooCommerce product ID
    sku VARCHAR(100),
    barcode VARCHAR(100),

    -- Product details
    title VARCHAR(500) NOT NULL,
    description TEXT,
    product_type VARCHAR(200),                   -- e.g., "T-Shirt", "Electronics"
    vendor VARCHAR(200),
    tags TEXT[],                                 -- Array of product tags

    -- Pricing
    price DECIMAL(12, 2) NOT NULL,
    compare_at_price DECIMAL(12, 2),             -- Original price for sale items
    cost_price DECIMAL(12, 2),                   -- Cost for margin calculations
    currency VARCHAR(3) DEFAULT 'EUR',

    -- Inventory
    inventory_quantity INTEGER DEFAULT 0,
    inventory_policy VARCHAR(50) DEFAULT 'deny', -- 'deny' or 'continue'
    in_stock BOOLEAN GENERATED ALWAYS AS (inventory_quantity > 0) STORED,

    -- Media
    image_url TEXT,
    image_urls TEXT[],

    -- Categories and collections
    collections TEXT[],                          -- Collection names/IDs
    category_path VARCHAR(500),                  -- e.g., "Apparel > Men > Shirts"

    -- AI/ML fields
    embedding vector(1536),                      -- OpenAI text-embedding-3-small
    embedding_text TEXT,                         -- Text used for embedding
    embedding_updated_at TIMESTAMPTZ,

    -- Performance metrics
    total_sold INTEGER DEFAULT 0,
    total_revenue DECIMAL(12, 2) DEFAULT 0,
    average_rating DECIMAL(3, 2),
    review_count INTEGER DEFAULT 0,

    -- Sync metadata
    source VARCHAR(50) NOT NULL,                 -- 'shopify', 'woocommerce', 'manual'
    last_synced_at TIMESTAMPTZ DEFAULT NOW(),
    sync_hash VARCHAR(64),                       -- Hash to detect changes

    -- Status
    status VARCHAR(50) DEFAULT 'active',         -- 'active', 'archived', 'draft'
    published_at TIMESTAMPTZ,

    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW(),

    UNIQUE(merchant_id, external_id)
);

-- Indexes for product_catalog
CREATE INDEX idx_product_catalog_merchant ON product_catalog(merchant_id);
CREATE INDEX idx_product_catalog_status ON product_catalog(merchant_id, status);
CREATE INDEX idx_product_catalog_type ON product_catalog(merchant_id, product_type);
CREATE INDEX idx_product_catalog_price ON product_catalog(merchant_id, price);
CREATE INDEX idx_product_catalog_in_stock ON product_catalog(merchant_id, in_stock);
CREATE INDEX idx_product_catalog_embedding ON product_catalog
    USING ivfflat (embedding vector_cosine_ops) WITH (lists = 100);

-- =====================================================
-- Table: product_relationships
-- Frequently bought together, upsells, cross-sells
-- =====================================================
CREATE TABLE IF NOT EXISTS product_relationships (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    merchant_id UUID NOT NULL REFERENCES merchants(id) ON DELETE CASCADE,

    -- Relationship
    source_product_id UUID NOT NULL REFERENCES product_catalog(id) ON DELETE CASCADE,
    target_product_id UUID NOT NULL REFERENCES product_catalog(id) ON DELETE CASCADE,

    -- Relationship type
    relationship_type VARCHAR(50) NOT NULL,      -- 'frequently_bought', 'upsell', 'cross_sell', 'accessory', 'alternative'

    -- Scoring
    confidence_score DECIMAL(5, 4) NOT NULL DEFAULT 0.5, -- 0-1 confidence
    co_purchase_count INTEGER DEFAULT 0,         -- Times bought together
    recommendation_count INTEGER DEFAULT 0,       -- Times recommended
    acceptance_count INTEGER DEFAULT 0,           -- Times accepted
    acceptance_rate DECIMAL(5, 4) GENERATED ALWAYS AS (
        CASE WHEN recommendation_count > 0
             THEN acceptance_count::DECIMAL / recommendation_count
             ELSE 0
        END
    ) STORED,

    -- AI-generated
    is_ai_generated BOOLEAN DEFAULT FALSE,
    ai_reasoning TEXT,                           -- Why AI suggested this

    -- Metadata
    source VARCHAR(50) DEFAULT 'analytics',      -- 'analytics', 'ai', 'manual'
    valid_from TIMESTAMPTZ DEFAULT NOW(),
    valid_until TIMESTAMPTZ,

    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW(),

    UNIQUE(merchant_id, source_product_id, target_product_id, relationship_type)
);

-- Indexes for product_relationships
CREATE INDEX idx_product_rel_merchant ON product_relationships(merchant_id);
CREATE INDEX idx_product_rel_source ON product_relationships(source_product_id);
CREATE INDEX idx_product_rel_target ON product_relationships(target_product_id);
CREATE INDEX idx_product_rel_type ON product_relationships(merchant_id, relationship_type);
CREATE INDEX idx_product_rel_confidence ON product_relationships(merchant_id, confidence_score DESC);

-- =====================================================
-- Table: upsell_recommendations
-- AI-generated recommendations per recovery case
-- =====================================================
CREATE TABLE IF NOT EXISTS upsell_recommendations (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    merchant_id UUID NOT NULL REFERENCES merchants(id) ON DELETE CASCADE,
    case_id UUID NOT NULL REFERENCES recovery_cases(id) ON DELETE CASCADE,
    customer_id UUID NOT NULL REFERENCES customers(id) ON DELETE CASCADE,

    -- Cart context
    original_cart_items JSONB NOT NULL,          -- Items in abandoned cart
    original_cart_total DECIMAL(12, 2) NOT NULL,

    -- Recommendations
    recommendations JSONB NOT NULL,              -- Array of recommended products
    /*
    recommendations structure:
    [
        {
            "product_id": "uuid",
            "external_id": "123",
            "title": "Product Name",
            "price": 29.99,
            "image_url": "...",
            "recommendation_type": "upsell|cross_sell|bundle|alternative",
            "reasoning": "Frequently bought with X",
            "confidence": 0.85,
            "discount_eligible": true,
            "suggested_discount": 10
        }
    ]
    */

    -- Bundle offer (if applicable)
    bundle_offer JSONB,                          -- Bundle configuration
    /*
    bundle_offer structure:
    {
        "bundle_name": "Complete Your Look",
        "products": ["uuid1", "uuid2"],
        "original_total": 89.99,
        "bundle_price": 74.99,
        "savings": 15.00,
        "savings_percent": 17,
        "discount_code": "BUNDLE-ABC123"
    }
    */

    -- AI metadata
    ai_model VARCHAR(100),                       -- Model used for recommendations
    ai_prompt_tokens INTEGER,
    ai_completion_tokens INTEGER,
    ai_reasoning TEXT,                           -- Full AI reasoning

    -- Performance tracking
    recommendation_shown BOOLEAN DEFAULT FALSE,
    shown_at TIMESTAMPTZ,
    shown_channel VARCHAR(50),                   -- 'email', 'sms', 'whatsapp'
    shown_touchpoint INTEGER,

    -- Customer actions
    products_viewed JSONB DEFAULT '[]',          -- Product IDs viewed
    products_added_to_cart JSONB DEFAULT '[]',   -- Product IDs added
    products_purchased JSONB DEFAULT '[]',       -- Product IDs purchased

    -- Revenue impact
    incremental_revenue DECIMAL(12, 2),          -- Additional revenue from recommendations

    -- Status
    status VARCHAR(50) DEFAULT 'pending',        -- 'pending', 'sent', 'viewed', 'converted', 'expired'
    expires_at TIMESTAMPTZ,

    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Indexes for upsell_recommendations
CREATE INDEX idx_upsell_rec_merchant ON upsell_recommendations(merchant_id);
CREATE INDEX idx_upsell_rec_case ON upsell_recommendations(case_id);
CREATE INDEX idx_upsell_rec_customer ON upsell_recommendations(customer_id);
CREATE INDEX idx_upsell_rec_status ON upsell_recommendations(merchant_id, status);
CREATE INDEX idx_upsell_rec_created ON upsell_recommendations(merchant_id, created_at DESC);

-- =====================================================
-- Table: discount_codes_generated
-- Track dynamically generated discount codes for bundles
-- =====================================================
CREATE TABLE IF NOT EXISTS discount_codes_generated (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    merchant_id UUID NOT NULL REFERENCES merchants(id) ON DELETE CASCADE,

    -- Discount details
    code VARCHAR(50) NOT NULL,
    discount_type VARCHAR(50) NOT NULL,          -- 'percentage', 'fixed_amount', 'bundle'
    discount_value DECIMAL(12, 2) NOT NULL,      -- Percentage or amount

    -- Scope
    applies_to VARCHAR(50) DEFAULT 'all',        -- 'all', 'specific_products', 'collections'
    product_ids JSONB,                           -- Specific product IDs if applicable
    minimum_purchase DECIMAL(12, 2),

    -- Usage limits
    usage_limit INTEGER DEFAULT 1,
    times_used INTEGER DEFAULT 0,
    one_per_customer BOOLEAN DEFAULT TRUE,

    -- Validity
    valid_from TIMESTAMPTZ DEFAULT NOW(),
    valid_until TIMESTAMPTZ NOT NULL,

    -- Association
    case_id UUID REFERENCES recovery_cases(id),
    customer_id UUID REFERENCES customers(id),
    recommendation_id UUID REFERENCES upsell_recommendations(id),

    -- External sync
    external_id VARCHAR(100),                    -- Shopify/WooCommerce discount ID
    synced_to_platform BOOLEAN DEFAULT FALSE,
    sync_error TEXT,

    -- Status
    status VARCHAR(50) DEFAULT 'active',         -- 'active', 'used', 'expired', 'cancelled'

    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW(),

    UNIQUE(merchant_id, code)
);

-- Indexes for discount_codes_generated
CREATE INDEX idx_discount_codes_merchant ON discount_codes_generated(merchant_id);
CREATE INDEX idx_discount_codes_code ON discount_codes_generated(code);
CREATE INDEX idx_discount_codes_case ON discount_codes_generated(case_id);
CREATE INDEX idx_discount_codes_customer ON discount_codes_generated(customer_id);
CREATE INDEX idx_discount_codes_status ON discount_codes_generated(merchant_id, status);

-- =====================================================
-- Function: find_similar_products
-- Find products similar to a given product using embeddings
-- =====================================================
CREATE OR REPLACE FUNCTION find_similar_products(
    p_merchant_id UUID,
    p_product_id UUID,
    p_limit INTEGER DEFAULT 5,
    p_exclude_same_type BOOLEAN DEFAULT FALSE
) RETURNS TABLE (
    product_id UUID,
    external_id VARCHAR(100),
    title VARCHAR(500),
    price DECIMAL(12, 2),
    image_url TEXT,
    product_type VARCHAR(200),
    similarity FLOAT
) AS $$
DECLARE
    v_embedding vector(1536);
    v_product_type VARCHAR(200);
BEGIN
    -- Get the source product's embedding
    SELECT pc.embedding, pc.product_type
    INTO v_embedding, v_product_type
    FROM product_catalog pc
    WHERE pc.id = p_product_id AND pc.merchant_id = p_merchant_id;

    IF v_embedding IS NULL THEN
        RETURN;
    END IF;

    RETURN QUERY
    SELECT
        pc.id,
        pc.external_id,
        pc.title,
        pc.price,
        pc.image_url,
        pc.product_type,
        1 - (pc.embedding <=> v_embedding) as similarity
    FROM product_catalog pc
    WHERE pc.merchant_id = p_merchant_id
      AND pc.id != p_product_id
      AND pc.status = 'active'
      AND pc.in_stock = TRUE
      AND pc.embedding IS NOT NULL
      AND (NOT p_exclude_same_type OR pc.product_type != v_product_type)
    ORDER BY pc.embedding <=> v_embedding
    LIMIT p_limit;
END;
$$ LANGUAGE plpgsql;

-- =====================================================
-- Function: get_upsell_candidates
-- Get upsell product candidates for a cart
-- =====================================================
CREATE OR REPLACE FUNCTION get_upsell_candidates(
    p_merchant_id UUID,
    p_product_ids UUID[],
    p_cart_total DECIMAL,
    p_limit INTEGER DEFAULT 3
) RETURNS TABLE (
    product_id UUID,
    external_id VARCHAR(100),
    title VARCHAR(500),
    price DECIMAL(12, 2),
    image_url TEXT,
    recommendation_type VARCHAR(50),
    confidence_score DECIMAL(5, 4),
    reasoning TEXT
) AS $$
BEGIN
    RETURN QUERY
    WITH cart_products AS (
        SELECT unnest(p_product_ids) as pid
    ),
    -- Get frequently bought together
    frequently_bought AS (
        SELECT DISTINCT ON (pr.target_product_id)
            pr.target_product_id,
            'frequently_bought' as rec_type,
            pr.confidence_score,
            'Frequently bought with items in your cart' as reason
        FROM product_relationships pr
        JOIN cart_products cp ON cp.pid = pr.source_product_id
        WHERE pr.merchant_id = p_merchant_id
          AND pr.relationship_type = 'frequently_bought'
          AND pr.target_product_id != ALL(p_product_ids)
          AND pr.confidence_score > 0.3
        ORDER BY pr.target_product_id, pr.confidence_score DESC
    ),
    -- Get upsells (higher priced alternatives)
    upsells AS (
        SELECT DISTINCT ON (pr.target_product_id)
            pr.target_product_id,
            'upsell' as rec_type,
            pr.confidence_score,
            'Upgrade to a premium version' as reason
        FROM product_relationships pr
        JOIN cart_products cp ON cp.pid = pr.source_product_id
        WHERE pr.merchant_id = p_merchant_id
          AND pr.relationship_type = 'upsell'
          AND pr.target_product_id != ALL(p_product_ids)
          AND pr.confidence_score > 0.4
        ORDER BY pr.target_product_id, pr.confidence_score DESC
    ),
    -- Get cross-sells (accessories)
    cross_sells AS (
        SELECT DISTINCT ON (pr.target_product_id)
            pr.target_product_id,
            'cross_sell' as rec_type,
            pr.confidence_score,
            'Complete your purchase with this accessory' as reason
        FROM product_relationships pr
        JOIN cart_products cp ON cp.pid = pr.source_product_id
        WHERE pr.merchant_id = p_merchant_id
          AND pr.relationship_type IN ('cross_sell', 'accessory')
          AND pr.target_product_id != ALL(p_product_ids)
          AND pr.confidence_score > 0.3
        ORDER BY pr.target_product_id, pr.confidence_score DESC
    ),
    all_candidates AS (
        SELECT * FROM frequently_bought
        UNION ALL
        SELECT * FROM upsells
        UNION ALL
        SELECT * FROM cross_sells
    )
    SELECT
        pc.id,
        pc.external_id,
        pc.title,
        pc.price,
        pc.image_url,
        ac.rec_type,
        ac.confidence_score,
        ac.reason
    FROM all_candidates ac
    JOIN product_catalog pc ON pc.id = ac.target_product_id
    WHERE pc.status = 'active'
      AND pc.in_stock = TRUE
      AND pc.price <= p_cart_total * 0.5  -- Don't recommend items > 50% of cart
    ORDER BY ac.confidence_score DESC
    LIMIT p_limit;
END;
$$ LANGUAGE plpgsql;

-- =====================================================
-- Function: generate_bundle_code
-- Generate unique bundle discount code
-- =====================================================
CREATE OR REPLACE FUNCTION generate_bundle_code(
    p_merchant_id UUID,
    p_case_id UUID,
    p_customer_id UUID,
    p_discount_percent INTEGER,
    p_product_ids UUID[],
    p_valid_hours INTEGER DEFAULT 48
) RETURNS JSON AS $$
DECLARE
    v_code VARCHAR(50);
    v_discount_id UUID;
BEGIN
    -- Generate unique code
    v_code := 'BUNDLE-' || UPPER(SUBSTRING(gen_random_uuid()::TEXT, 1, 8));

    -- Insert discount code
    INSERT INTO discount_codes_generated (
        merchant_id,
        code,
        discount_type,
        discount_value,
        applies_to,
        product_ids,
        usage_limit,
        one_per_customer,
        valid_until,
        case_id,
        customer_id
    ) VALUES (
        p_merchant_id,
        v_code,
        'percentage',
        p_discount_percent,
        'specific_products',
        to_jsonb(p_product_ids),
        1,
        TRUE,
        NOW() + (p_valid_hours || ' hours')::INTERVAL,
        p_case_id,
        p_customer_id
    )
    RETURNING id INTO v_discount_id;

    RETURN json_build_object(
        'success', TRUE,
        'discount_id', v_discount_id,
        'code', v_code,
        'discount_percent', p_discount_percent,
        'valid_until', NOW() + (p_valid_hours || ' hours')::INTERVAL,
        'product_ids', p_product_ids
    );
END;
$$ LANGUAGE plpgsql;

-- =====================================================
-- Function: get_merchandising_stats
-- Get merchandising AI performance statistics
-- =====================================================
CREATE OR REPLACE FUNCTION get_merchandising_stats(
    p_merchant_id UUID,
    p_days INTEGER DEFAULT 30
) RETURNS JSON AS $$
DECLARE
    v_stats JSON;
BEGIN
    SELECT json_build_object(
        'product_catalog', (
            SELECT json_build_object(
                'total_products', COUNT(*),
                'active_products', COUNT(*) FILTER (WHERE status = 'active'),
                'with_embeddings', COUNT(*) FILTER (WHERE embedding IS NOT NULL),
                'in_stock', COUNT(*) FILTER (WHERE in_stock = TRUE)
            )
            FROM product_catalog
            WHERE merchant_id = p_merchant_id
        ),
        'relationships', (
            SELECT json_build_object(
                'total', COUNT(*),
                'frequently_bought', COUNT(*) FILTER (WHERE relationship_type = 'frequently_bought'),
                'upsells', COUNT(*) FILTER (WHERE relationship_type = 'upsell'),
                'cross_sells', COUNT(*) FILTER (WHERE relationship_type IN ('cross_sell', 'accessory')),
                'ai_generated', COUNT(*) FILTER (WHERE is_ai_generated = TRUE)
            )
            FROM product_relationships
            WHERE merchant_id = p_merchant_id
        ),
        'recommendations', (
            SELECT json_build_object(
                'total_generated', COUNT(*),
                'shown', COUNT(*) FILTER (WHERE recommendation_shown = TRUE),
                'converted', COUNT(*) FILTER (WHERE status = 'converted'),
                'conversion_rate', ROUND(
                    COUNT(*) FILTER (WHERE status = 'converted')::DECIMAL /
                    NULLIF(COUNT(*) FILTER (WHERE recommendation_shown = TRUE), 0) * 100,
                    1
                ),
                'total_incremental_revenue', COALESCE(SUM(incremental_revenue), 0)
            )
            FROM upsell_recommendations
            WHERE merchant_id = p_merchant_id
              AND created_at >= NOW() - (p_days || ' days')::INTERVAL
        ),
        'bundle_codes', (
            SELECT json_build_object(
                'total_generated', COUNT(*),
                'used', COUNT(*) FILTER (WHERE times_used > 0),
                'active', COUNT(*) FILTER (WHERE status = 'active' AND valid_until > NOW())
            )
            FROM discount_codes_generated
            WHERE merchant_id = p_merchant_id
              AND created_at >= NOW() - (p_days || ' days')::INTERVAL
        ),
        'top_recommended_products', (
            SELECT COALESCE(json_agg(t), '[]'::json)
            FROM (
                SELECT
                    pc.title,
                    pc.external_id,
                    COUNT(*) as times_recommended,
                    COUNT(*) FILTER (WHERE ur.status = 'converted') as times_converted
                FROM upsell_recommendations ur
                CROSS JOIN LATERAL jsonb_array_elements(ur.recommendations) as rec
                JOIN product_catalog pc ON pc.id = (rec->>'product_id')::UUID
                WHERE ur.merchant_id = p_merchant_id
                  AND ur.created_at >= NOW() - (p_days || ' days')::INTERVAL
                GROUP BY pc.id, pc.title, pc.external_id
                ORDER BY times_recommended DESC
                LIMIT 5
            ) t
        )
    ) INTO v_stats;

    RETURN v_stats;
END;
$$ LANGUAGE plpgsql;

-- =====================================================
-- Function: sync_product_from_external
-- Upsert product from Shopify/WooCommerce
-- =====================================================
CREATE OR REPLACE FUNCTION sync_product_from_external(
    p_merchant_id UUID,
    p_source VARCHAR(50),
    p_product_data JSONB
) RETURNS JSON AS $$
DECLARE
    v_product_id UUID;
    v_is_new BOOLEAN := FALSE;
    v_sync_hash VARCHAR(64);
BEGIN
    -- Calculate sync hash to detect changes
    v_sync_hash := encode(sha256(p_product_data::TEXT::bytea), 'hex');

    -- Check if product exists and hash matches
    SELECT id INTO v_product_id
    FROM product_catalog
    WHERE merchant_id = p_merchant_id
      AND external_id = p_product_data->>'external_id'
      AND sync_hash = v_sync_hash;

    IF v_product_id IS NOT NULL THEN
        -- No changes, just update last_synced_at
        UPDATE product_catalog
        SET last_synced_at = NOW()
        WHERE id = v_product_id;

        RETURN json_build_object(
            'success', TRUE,
            'product_id', v_product_id,
            'action', 'unchanged'
        );
    END IF;

    -- Upsert product
    INSERT INTO product_catalog (
        merchant_id,
        external_id,
        sku,
        barcode,
        title,
        description,
        product_type,
        vendor,
        tags,
        price,
        compare_at_price,
        cost_price,
        currency,
        inventory_quantity,
        inventory_policy,
        image_url,
        image_urls,
        collections,
        category_path,
        source,
        sync_hash,
        status,
        published_at
    ) VALUES (
        p_merchant_id,
        p_product_data->>'external_id',
        p_product_data->>'sku',
        p_product_data->>'barcode',
        p_product_data->>'title',
        p_product_data->>'description',
        p_product_data->>'product_type',
        p_product_data->>'vendor',
        ARRAY(SELECT jsonb_array_elements_text(COALESCE(p_product_data->'tags', '[]'))),
        (p_product_data->>'price')::DECIMAL,
        (p_product_data->>'compare_at_price')::DECIMAL,
        (p_product_data->>'cost_price')::DECIMAL,
        COALESCE(p_product_data->>'currency', 'EUR'),
        COALESCE((p_product_data->>'inventory_quantity')::INTEGER, 0),
        COALESCE(p_product_data->>'inventory_policy', 'deny'),
        p_product_data->>'image_url',
        ARRAY(SELECT jsonb_array_elements_text(COALESCE(p_product_data->'image_urls', '[]'))),
        ARRAY(SELECT jsonb_array_elements_text(COALESCE(p_product_data->'collections', '[]'))),
        p_product_data->>'category_path',
        p_source,
        v_sync_hash,
        COALESCE(p_product_data->>'status', 'active'),
        (p_product_data->>'published_at')::TIMESTAMPTZ
    )
    ON CONFLICT (merchant_id, external_id) DO UPDATE SET
        sku = EXCLUDED.sku,
        barcode = EXCLUDED.barcode,
        title = EXCLUDED.title,
        description = EXCLUDED.description,
        product_type = EXCLUDED.product_type,
        vendor = EXCLUDED.vendor,
        tags = EXCLUDED.tags,
        price = EXCLUDED.price,
        compare_at_price = EXCLUDED.compare_at_price,
        cost_price = EXCLUDED.cost_price,
        currency = EXCLUDED.currency,
        inventory_quantity = EXCLUDED.inventory_quantity,
        inventory_policy = EXCLUDED.inventory_policy,
        image_url = EXCLUDED.image_url,
        image_urls = EXCLUDED.image_urls,
        collections = EXCLUDED.collections,
        category_path = EXCLUDED.category_path,
        sync_hash = EXCLUDED.sync_hash,
        status = EXCLUDED.status,
        published_at = EXCLUDED.published_at,
        last_synced_at = NOW(),
        updated_at = NOW()
    RETURNING id, (xmax = 0) INTO v_product_id, v_is_new;

    RETURN json_build_object(
        'success', TRUE,
        'product_id', v_product_id,
        'action', CASE WHEN v_is_new THEN 'created' ELSE 'updated' END
    );
END;
$$ LANGUAGE plpgsql;

-- =====================================================
-- RLS Policies
-- =====================================================

-- product_catalog policies
ALTER TABLE product_catalog ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Merchants can view own products"
    ON product_catalog FOR SELECT
    USING (merchant_id = current_setting('app.current_merchant_id')::UUID);

CREATE POLICY "Merchants can manage own products"
    ON product_catalog FOR ALL
    USING (merchant_id = current_setting('app.current_merchant_id')::UUID);

-- product_relationships policies
ALTER TABLE product_relationships ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Merchants can view own relationships"
    ON product_relationships FOR SELECT
    USING (merchant_id = current_setting('app.current_merchant_id')::UUID);

CREATE POLICY "Merchants can manage own relationships"
    ON product_relationships FOR ALL
    USING (merchant_id = current_setting('app.current_merchant_id')::UUID);

-- upsell_recommendations policies
ALTER TABLE upsell_recommendations ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Merchants can view own recommendations"
    ON upsell_recommendations FOR SELECT
    USING (merchant_id = current_setting('app.current_merchant_id')::UUID);

CREATE POLICY "Merchants can manage own recommendations"
    ON upsell_recommendations FOR ALL
    USING (merchant_id = current_setting('app.current_merchant_id')::UUID);

-- discount_codes_generated policies
ALTER TABLE discount_codes_generated ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Merchants can view own discount codes"
    ON discount_codes_generated FOR SELECT
    USING (merchant_id = current_setting('app.current_merchant_id')::UUID);

CREATE POLICY "Merchants can manage own discount codes"
    ON discount_codes_generated FOR ALL
    USING (merchant_id = current_setting('app.current_merchant_id')::UUID);

-- =====================================================
-- Triggers
-- =====================================================

-- Update timestamp triggers
CREATE TRIGGER update_product_catalog_updated_at
    BEFORE UPDATE ON product_catalog
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

CREATE TRIGGER update_product_relationships_updated_at
    BEFORE UPDATE ON product_relationships
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

CREATE TRIGGER update_upsell_recommendations_updated_at
    BEFORE UPDATE ON upsell_recommendations
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

CREATE TRIGGER update_discount_codes_generated_updated_at
    BEFORE UPDATE ON discount_codes_generated
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

-- =====================================================
-- Sample Data (for testing)
-- =====================================================

-- Insert sample products (uncomment for testing)
/*
INSERT INTO product_catalog (merchant_id, external_id, title, description, product_type, price, inventory_quantity, image_url, source, status)
VALUES
    ('your-merchant-uuid', 'PROD-001', 'Classic White T-Shirt', 'Premium cotton t-shirt', 'T-Shirt', 29.99, 100, 'https://example.com/tshirt.jpg', 'manual', 'active'),
    ('your-merchant-uuid', 'PROD-002', 'Leather Belt', 'Genuine leather belt', 'Accessories', 49.99, 50, 'https://example.com/belt.jpg', 'manual', 'active'),
    ('your-merchant-uuid', 'PROD-003', 'Premium Jeans', 'Slim fit denim jeans', 'Pants', 89.99, 75, 'https://example.com/jeans.jpg', 'manual', 'active');

-- Insert sample relationships
INSERT INTO product_relationships (merchant_id, source_product_id, target_product_id, relationship_type, confidence_score, co_purchase_count)
SELECT
    'your-merchant-uuid',
    (SELECT id FROM product_catalog WHERE external_id = 'PROD-001'),
    (SELECT id FROM product_catalog WHERE external_id = 'PROD-002'),
    'frequently_bought',
    0.75,
    42;
*/

COMMENT ON TABLE product_catalog IS 'Cached product data from e-commerce platforms with AI embeddings';
COMMENT ON TABLE product_relationships IS 'Product associations for recommendations (frequently bought, upsell, cross-sell)';
COMMENT ON TABLE upsell_recommendations IS 'AI-generated product recommendations per recovery case';
COMMENT ON TABLE discount_codes_generated IS 'Dynamically generated discount codes for bundle offers';
