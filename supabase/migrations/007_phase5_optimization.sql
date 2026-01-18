-- Revenue Recovery Engine - Phase 5: Optimization Features Migration
-- ==================================================================
-- Run this after 006_phase4_vip_analytics.sql

-- ============================================
-- Browse Events Table
-- Stores browsing behavior for abandonment detection
-- ============================================
CREATE TABLE IF NOT EXISTS public.browse_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    -- Session identification
    session_id TEXT NOT NULL,
    visitor_id TEXT, -- Anonymous or known
    customer_id UUID REFERENCES public.customers(id) ON DELETE SET NULL,

    -- Event details
    event_type TEXT NOT NULL CHECK (event_type IN (
        'page_view',
        'product_view',
        'category_view',
        'cart_view',
        'checkout_start',
        'exit_intent',
        'session_end'
    )),

    -- Page/product data
    page_url TEXT,
    page_title TEXT,
    product_id TEXT,
    product_name TEXT,
    product_price DECIMAL(10,2),
    product_currency TEXT DEFAULT 'EUR',
    category TEXT,

    -- Session metrics
    time_on_page INTEGER, -- seconds
    scroll_depth INTEGER, -- percentage 0-100

    -- Device/source info
    device_type TEXT CHECK (device_type IN ('desktop', 'mobile', 'tablet')),
    traffic_source TEXT,
    referrer TEXT,

    -- Intent signals
    has_exit_intent BOOLEAN DEFAULT FALSE,
    products_viewed INTEGER DEFAULT 0,
    total_time_on_site INTEGER DEFAULT 0, -- seconds

    metadata JSONB DEFAULT '{}',
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Indexes for browse events
CREATE INDEX IF NOT EXISTS idx_browse_events_session ON public.browse_events(session_id);
CREATE INDEX IF NOT EXISTS idx_browse_events_visitor ON public.browse_events(visitor_id);
CREATE INDEX IF NOT EXISTS idx_browse_events_customer ON public.browse_events(customer_id);
CREATE INDEX IF NOT EXISTS idx_browse_events_created ON public.browse_events(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_browse_events_type ON public.browse_events(event_type);

-- ============================================
-- Browse Sessions Table
-- Aggregated session data for scoring
-- ============================================
CREATE TABLE IF NOT EXISTS public.browse_sessions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    session_id TEXT NOT NULL UNIQUE,
    visitor_id TEXT,
    customer_id UUID REFERENCES public.customers(id) ON DELETE SET NULL,

    -- Session metrics
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    ended_at TIMESTAMPTZ,
    total_duration INTEGER DEFAULT 0, -- seconds

    -- Engagement metrics
    pages_viewed INTEGER DEFAULT 0,
    products_viewed INTEGER DEFAULT 0,
    categories_viewed INTEGER DEFAULT 0,
    max_product_price DECIMAL(10,2) DEFAULT 0,
    total_product_value DECIMAL(10,2) DEFAULT 0,

    -- Intent signals
    had_exit_intent BOOLEAN DEFAULT FALSE,
    reached_cart BOOLEAN DEFAULT FALSE,
    reached_checkout BOOLEAN DEFAULT FALSE,

    -- Scoring
    intent_score INTEGER DEFAULT 0,

    -- Recovery tracking
    recovery_case_id UUID REFERENCES public.recovery_cases(id) ON DELETE SET NULL,
    converted BOOLEAN DEFAULT FALSE,

    metadata JSONB DEFAULT '{}',
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Indexes for browse sessions
CREATE INDEX IF NOT EXISTS idx_browse_sessions_visitor ON public.browse_sessions(visitor_id);
CREATE INDEX IF NOT EXISTS idx_browse_sessions_customer ON public.browse_sessions(customer_id);
CREATE INDEX IF NOT EXISTS idx_browse_sessions_score ON public.browse_sessions(intent_score DESC);
CREATE INDEX IF NOT EXISTS idx_browse_sessions_started ON public.browse_sessions(started_at DESC);

-- ============================================
-- A/B Tests Table
-- Test definitions and configuration
-- ============================================
CREATE TABLE IF NOT EXISTS public.ab_tests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    -- Test identification
    test_name TEXT NOT NULL UNIQUE,
    test_type TEXT NOT NULL CHECK (test_type IN (
        'subject_line',
        'email_content',
        'discount_amount',
        'send_time',
        'channel_order',
        'sequence_timing',
        'landing_page'
    )),

    -- Test scope
    sequence_type TEXT, -- NULL = all sequences
    step_number INTEGER, -- NULL = all steps
    channel TEXT, -- NULL = all channels

    -- Test status
    status TEXT NOT NULL DEFAULT 'draft' CHECK (status IN (
        'draft',
        'active',
        'paused',
        'concluded'
    )),

    -- Sample size and duration
    target_sample_size INTEGER DEFAULT 1000,
    min_sample_per_variant INTEGER DEFAULT 100,
    max_duration_days INTEGER DEFAULT 30,

    -- Statistical settings
    confidence_level DECIMAL(4,3) DEFAULT 0.95, -- 95%
    minimum_effect_size DECIMAL(4,3) DEFAULT 0.05, -- 5% improvement

    -- Results
    winning_variant_id UUID,
    concluded_at TIMESTAMPTZ,
    conclusion_reason TEXT,

    -- Metadata
    description TEXT,
    created_by TEXT,
    metadata JSONB DEFAULT '{}',

    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Indexes for A/B tests
CREATE INDEX IF NOT EXISTS idx_ab_tests_status ON public.ab_tests(status);
CREATE INDEX IF NOT EXISTS idx_ab_tests_type ON public.ab_tests(test_type);
CREATE INDEX IF NOT EXISTS idx_ab_tests_sequence ON public.ab_tests(sequence_type);

-- ============================================
-- A/B Test Variants Table
-- Individual variants within a test
-- ============================================
CREATE TABLE IF NOT EXISTS public.ab_test_variants (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    test_id UUID NOT NULL REFERENCES public.ab_tests(id) ON DELETE CASCADE,

    -- Variant identification
    variant_name TEXT NOT NULL,
    is_control BOOLEAN DEFAULT FALSE,

    -- Traffic allocation
    traffic_percentage INTEGER NOT NULL DEFAULT 50 CHECK (traffic_percentage >= 0 AND traffic_percentage <= 100),

    -- Variant content (depends on test_type)
    content JSONB NOT NULL DEFAULT '{}',
    -- Examples:
    -- subject_line: {"subject": "Don't forget your cart!"}
    -- discount_amount: {"discount_percent": 10}
    -- send_time: {"delay_hours": 1}
    -- channel_order: {"channels": ["email", "sms", "whatsapp"]}

    -- Results tracking
    impressions INTEGER DEFAULT 0,
    conversions INTEGER DEFAULT 0,
    revenue DECIMAL(12,2) DEFAULT 0,

    -- Calculated metrics (updated periodically)
    conversion_rate DECIMAL(6,4) DEFAULT 0,
    revenue_per_impression DECIMAL(10,4) DEFAULT 0,

    metadata JSONB DEFAULT '{}',
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW(),

    UNIQUE(test_id, variant_name)
);

-- Indexes for variants
CREATE INDEX IF NOT EXISTS idx_ab_variants_test ON public.ab_test_variants(test_id);
CREATE INDEX IF NOT EXISTS idx_ab_variants_control ON public.ab_test_variants(is_control) WHERE is_control = TRUE;

-- ============================================
-- A/B Test Assignments Table
-- Track which variant each case/customer received
-- ============================================
CREATE TABLE IF NOT EXISTS public.ab_test_assignments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    test_id UUID NOT NULL REFERENCES public.ab_tests(id) ON DELETE CASCADE,
    variant_id UUID NOT NULL REFERENCES public.ab_test_variants(id) ON DELETE CASCADE,

    -- Assignment target
    case_id UUID REFERENCES public.recovery_cases(id) ON DELETE CASCADE,
    customer_id UUID REFERENCES public.customers(id) ON DELETE CASCADE,

    -- Outcome tracking
    converted BOOLEAN DEFAULT FALSE,
    conversion_value DECIMAL(10,2),
    converted_at TIMESTAMPTZ,

    -- Assignment metadata
    assigned_at TIMESTAMPTZ DEFAULT NOW(),

    -- Ensure one assignment per test per case
    UNIQUE(test_id, case_id)
);

-- Indexes for assignments
CREATE INDEX IF NOT EXISTS idx_ab_assignments_test ON public.ab_test_assignments(test_id);
CREATE INDEX IF NOT EXISTS idx_ab_assignments_variant ON public.ab_test_assignments(variant_id);
CREATE INDEX IF NOT EXISTS idx_ab_assignments_case ON public.ab_test_assignments(case_id);
CREATE INDEX IF NOT EXISTS idx_ab_assignments_customer ON public.ab_test_assignments(customer_id);

-- ============================================
-- WhatsApp Messages Table
-- Track WhatsApp message status
-- ============================================
CREATE TABLE IF NOT EXISTS public.whatsapp_messages (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    -- Message identification
    wa_message_id TEXT UNIQUE, -- WhatsApp's message ID
    case_id UUID REFERENCES public.recovery_cases(id) ON DELETE CASCADE,
    customer_id UUID REFERENCES public.customers(id) ON DELETE CASCADE,
    touchpoint_id UUID REFERENCES public.touchpoints(id) ON DELETE SET NULL,

    -- Message details
    phone_number TEXT NOT NULL,
    template_name TEXT NOT NULL,
    template_language TEXT DEFAULT 'en',

    -- Status tracking
    status TEXT DEFAULT 'pending' CHECK (status IN (
        'pending',
        'sent',
        'delivered',
        'read',
        'failed'
    )),

    -- Timestamps
    sent_at TIMESTAMPTZ,
    delivered_at TIMESTAMPTZ,
    read_at TIMESTAMPTZ,
    failed_at TIMESTAMPTZ,

    -- Error info
    error_code TEXT,
    error_message TEXT,

    metadata JSONB DEFAULT '{}',
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Indexes for WhatsApp messages
CREATE INDEX IF NOT EXISTS idx_whatsapp_wa_id ON public.whatsapp_messages(wa_message_id);
CREATE INDEX IF NOT EXISTS idx_whatsapp_case ON public.whatsapp_messages(case_id);
CREATE INDEX IF NOT EXISTS idx_whatsapp_customer ON public.whatsapp_messages(customer_id);
CREATE INDEX IF NOT EXISTS idx_whatsapp_status ON public.whatsapp_messages(status);

-- ============================================
-- Add WhatsApp columns to daily stats
-- ============================================
ALTER TABLE public.daily_revenue_stats
ADD COLUMN IF NOT EXISTS whatsapp_delivered INTEGER DEFAULT 0,
ADD COLUMN IF NOT EXISTS whatsapp_read INTEGER DEFAULT 0,
ADD COLUMN IF NOT EXISTS browse_cases_created INTEGER DEFAULT 0,
ADD COLUMN IF NOT EXISTS browse_conversions INTEGER DEFAULT 0,
ADD COLUMN IF NOT EXISTS ab_tests_active INTEGER DEFAULT 0;

-- ============================================
-- FUNCTION: Update browse session
-- Aggregates events into session summary
-- ============================================
CREATE OR REPLACE FUNCTION public.update_browse_session(
    p_session_id TEXT,
    p_visitor_id TEXT DEFAULT NULL,
    p_customer_id UUID DEFAULT NULL,
    p_event_type TEXT DEFAULT NULL,
    p_product_price DECIMAL DEFAULT NULL,
    p_duration_increment INTEGER DEFAULT 0
)
RETURNS UUID AS $$
DECLARE
    v_session_id UUID;
BEGIN
    -- Upsert session
    INSERT INTO public.browse_sessions (
        session_id,
        visitor_id,
        customer_id,
        started_at
    )
    VALUES (
        p_session_id,
        p_visitor_id,
        p_customer_id,
        NOW()
    )
    ON CONFLICT (session_id) DO UPDATE SET
        visitor_id = COALESCE(p_visitor_id, browse_sessions.visitor_id),
        customer_id = COALESCE(p_customer_id, browse_sessions.customer_id),
        total_duration = browse_sessions.total_duration + p_duration_increment,
        pages_viewed = browse_sessions.pages_viewed +
            CASE WHEN p_event_type = 'page_view' THEN 1 ELSE 0 END,
        products_viewed = browse_sessions.products_viewed +
            CASE WHEN p_event_type = 'product_view' THEN 1 ELSE 0 END,
        categories_viewed = browse_sessions.categories_viewed +
            CASE WHEN p_event_type = 'category_view' THEN 1 ELSE 0 END,
        max_product_price = GREATEST(
            browse_sessions.max_product_price,
            COALESCE(p_product_price, 0)
        ),
        total_product_value = browse_sessions.total_product_value +
            COALESCE(p_product_price, 0),
        had_exit_intent = browse_sessions.had_exit_intent OR
            (p_event_type = 'exit_intent'),
        reached_cart = browse_sessions.reached_cart OR
            (p_event_type = 'cart_view'),
        reached_checkout = browse_sessions.reached_checkout OR
            (p_event_type = 'checkout_start'),
        ended_at = CASE
            WHEN p_event_type IN ('exit_intent', 'session_end') THEN NOW()
            ELSE browse_sessions.ended_at
        END,
        updated_at = NOW()
    RETURNING id INTO v_session_id;

    RETURN v_session_id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: Calculate browse intent score
-- Scores a session's purchase intent
-- ============================================
CREATE OR REPLACE FUNCTION public.calculate_browse_intent_score(
    p_session_id TEXT
)
RETURNS INTEGER AS $$
DECLARE
    v_session RECORD;
    v_score INTEGER := 0;
BEGIN
    -- Get session data
    SELECT * INTO v_session
    FROM public.browse_sessions
    WHERE session_id = p_session_id;

    IF NOT FOUND THEN
        RETURN 0;
    END IF;

    -- Products viewed (10-30 points)
    v_score := v_score + LEAST(v_session.products_viewed * 10, 30);

    -- Time on site (5-25 points, 1 point per 12 seconds, max 25)
    v_score := v_score + LEAST(v_session.total_duration / 12, 25);

    -- Max product price viewed (10-20 points)
    IF v_session.max_product_price >= 200 THEN
        v_score := v_score + 20;
    ELSIF v_session.max_product_price >= 100 THEN
        v_score := v_score + 15;
    ELSIF v_session.max_product_price >= 50 THEN
        v_score := v_score + 10;
    END IF;

    -- Exit intent signal (15 points)
    IF v_session.had_exit_intent THEN
        v_score := v_score + 15;
    END IF;

    -- Reached cart (20 points)
    IF v_session.reached_cart THEN
        v_score := v_score + 20;
    END IF;

    -- Reached checkout (25 points)
    IF v_session.reached_checkout THEN
        v_score := v_score + 25;
    END IF;

    -- Known customer bonus (10 points)
    IF v_session.customer_id IS NOT NULL THEN
        v_score := v_score + 10;
    END IF;

    -- Update session with score
    UPDATE public.browse_sessions
    SET intent_score = v_score, updated_at = NOW()
    WHERE session_id = p_session_id;

    RETURN v_score;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: Assign A/B test variant
-- Weighted random assignment
-- ============================================
CREATE OR REPLACE FUNCTION public.assign_ab_test_variant(
    p_test_id UUID,
    p_case_id UUID,
    p_customer_id UUID DEFAULT NULL
)
RETURNS JSONB AS $$
DECLARE
    v_test RECORD;
    v_variant RECORD;
    v_existing RECORD;
    v_random DECIMAL;
    v_cumulative INTEGER := 0;
    v_assignment_id UUID;
BEGIN
    -- Check for existing assignment
    SELECT * INTO v_existing
    FROM public.ab_test_assignments
    WHERE test_id = p_test_id AND case_id = p_case_id;

    IF FOUND THEN
        -- Return existing assignment
        SELECT * INTO v_variant
        FROM public.ab_test_variants
        WHERE id = v_existing.variant_id;

        RETURN jsonb_build_object(
            'assignment_id', v_existing.id,
            'variant_id', v_variant.id,
            'variant_name', v_variant.variant_name,
            'is_control', v_variant.is_control,
            'content', v_variant.content,
            'already_assigned', true
        );
    END IF;

    -- Get test
    SELECT * INTO v_test
    FROM public.ab_tests
    WHERE id = p_test_id AND status = 'active';

    IF NOT FOUND THEN
        RETURN jsonb_build_object('error', 'Test not found or not active');
    END IF;

    -- Weighted random selection
    v_random := random() * 100;

    FOR v_variant IN
        SELECT * FROM public.ab_test_variants
        WHERE test_id = p_test_id
        ORDER BY is_control DESC, id -- Control first, then by ID
    LOOP
        v_cumulative := v_cumulative + v_variant.traffic_percentage;
        IF v_random <= v_cumulative THEN
            -- Create assignment
            INSERT INTO public.ab_test_assignments (
                test_id,
                variant_id,
                case_id,
                customer_id
            )
            VALUES (
                p_test_id,
                v_variant.id,
                p_case_id,
                p_customer_id
            )
            RETURNING id INTO v_assignment_id;

            -- Increment impressions
            UPDATE public.ab_test_variants
            SET impressions = impressions + 1, updated_at = NOW()
            WHERE id = v_variant.id;

            RETURN jsonb_build_object(
                'assignment_id', v_assignment_id,
                'variant_id', v_variant.id,
                'variant_name', v_variant.variant_name,
                'is_control', v_variant.is_control,
                'content', v_variant.content,
                'already_assigned', false
            );
        END IF;
    END LOOP;

    -- Fallback to control if percentages don't add up
    SELECT * INTO v_variant
    FROM public.ab_test_variants
    WHERE test_id = p_test_id AND is_control = TRUE
    LIMIT 1;

    IF FOUND THEN
        INSERT INTO public.ab_test_assignments (
            test_id,
            variant_id,
            case_id,
            customer_id
        )
        VALUES (
            p_test_id,
            v_variant.id,
            p_case_id,
            p_customer_id
        )
        RETURNING id INTO v_assignment_id;

        UPDATE public.ab_test_variants
        SET impressions = impressions + 1, updated_at = NOW()
        WHERE id = v_variant.id;

        RETURN jsonb_build_object(
            'assignment_id', v_assignment_id,
            'variant_id', v_variant.id,
            'variant_name', v_variant.variant_name,
            'is_control', v_variant.is_control,
            'content', v_variant.content,
            'already_assigned', false
        );
    END IF;

    RETURN jsonb_build_object('error', 'No variants found');
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: Record A/B test conversion
-- Updates variant stats when conversion occurs
-- ============================================
CREATE OR REPLACE FUNCTION public.record_ab_conversion(
    p_case_id UUID,
    p_conversion_value DECIMAL DEFAULT NULL
)
RETURNS INTEGER AS $$
DECLARE
    v_updated INTEGER := 0;
BEGIN
    -- Update all assignments for this case
    UPDATE public.ab_test_assignments
    SET
        converted = TRUE,
        conversion_value = p_conversion_value,
        converted_at = NOW()
    WHERE case_id = p_case_id
      AND converted = FALSE;

    GET DIAGNOSTICS v_updated = ROW_COUNT;

    -- Update variant stats
    UPDATE public.ab_test_variants v
    SET
        conversions = conversions + 1,
        revenue = revenue + COALESCE(p_conversion_value, 0),
        conversion_rate = (conversions + 1)::DECIMAL / NULLIF(impressions, 0),
        revenue_per_impression = (revenue + COALESCE(p_conversion_value, 0)) / NULLIF(impressions, 0),
        updated_at = NOW()
    FROM public.ab_test_assignments a
    WHERE a.variant_id = v.id
      AND a.case_id = p_case_id
      AND a.converted = TRUE;

    RETURN v_updated;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: Get A/B test results
-- Returns statistical analysis of test
-- ============================================
CREATE OR REPLACE FUNCTION public.get_ab_test_results(
    p_test_id UUID
)
RETURNS JSONB AS $$
DECLARE
    v_test RECORD;
    v_control RECORD;
    v_variants JSONB;
    v_z_score DECIMAL;
    v_p_value DECIMAL;
    v_is_significant BOOLEAN;
BEGIN
    -- Get test
    SELECT * INTO v_test
    FROM public.ab_tests
    WHERE id = p_test_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('error', 'Test not found');
    END IF;

    -- Get control variant
    SELECT * INTO v_control
    FROM public.ab_test_variants
    WHERE test_id = p_test_id AND is_control = TRUE;

    -- Get all variants with stats
    SELECT jsonb_agg(
        jsonb_build_object(
            'id', id,
            'name', variant_name,
            'is_control', is_control,
            'impressions', impressions,
            'conversions', conversions,
            'revenue', revenue,
            'conversion_rate', ROUND(conversion_rate * 100, 2),
            'revenue_per_impression', ROUND(revenue_per_impression, 2),
            'lift_vs_control', CASE
                WHEN is_control THEN 0
                WHEN v_control.conversion_rate > 0 THEN
                    ROUND(((conversion_rate - v_control.conversion_rate) / v_control.conversion_rate) * 100, 2)
                ELSE NULL
            END
        )
    )
    INTO v_variants
    FROM public.ab_test_variants
    WHERE test_id = p_test_id
    ORDER BY is_control DESC, conversion_rate DESC;

    RETURN jsonb_build_object(
        'test_id', v_test.id,
        'test_name', v_test.test_name,
        'test_type', v_test.test_type,
        'status', v_test.status,
        'target_sample_size', v_test.target_sample_size,
        'confidence_level', v_test.confidence_level,
        'variants', v_variants,
        'total_impressions', (
            SELECT SUM(impressions) FROM public.ab_test_variants WHERE test_id = p_test_id
        ),
        'total_conversions', (
            SELECT SUM(conversions) FROM public.ab_test_variants WHERE test_id = p_test_id
        ),
        'winning_variant_id', v_test.winning_variant_id,
        'concluded_at', v_test.concluded_at,
        'conclusion_reason', v_test.conclusion_reason
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: Conclude A/B test
-- Marks test complete and identifies winner
-- ============================================
CREATE OR REPLACE FUNCTION public.conclude_ab_test(
    p_test_id UUID,
    p_reason TEXT DEFAULT 'manual'
)
RETURNS JSONB AS $$
DECLARE
    v_winner RECORD;
BEGIN
    -- Find best performing variant
    SELECT * INTO v_winner
    FROM public.ab_test_variants
    WHERE test_id = p_test_id
    ORDER BY conversion_rate DESC
    LIMIT 1;

    -- Update test
    UPDATE public.ab_tests
    SET
        status = 'concluded',
        winning_variant_id = v_winner.id,
        concluded_at = NOW(),
        conclusion_reason = p_reason,
        updated_at = NOW()
    WHERE id = p_test_id;

    RETURN jsonb_build_object(
        'test_id', p_test_id,
        'winning_variant_id', v_winner.id,
        'winning_variant_name', v_winner.variant_name,
        'winning_conversion_rate', ROUND(v_winner.conversion_rate * 100, 2),
        'conclusion_reason', p_reason
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: Update WhatsApp message status
-- Called by webhook callback
-- ============================================
CREATE OR REPLACE FUNCTION public.update_whatsapp_status(
    p_wa_message_id TEXT,
    p_status TEXT,
    p_error_code TEXT DEFAULT NULL,
    p_error_message TEXT DEFAULT NULL
)
RETURNS BOOLEAN AS $$
BEGIN
    UPDATE public.whatsapp_messages
    SET
        status = p_status,
        sent_at = CASE WHEN p_status = 'sent' AND sent_at IS NULL THEN NOW() ELSE sent_at END,
        delivered_at = CASE WHEN p_status = 'delivered' AND delivered_at IS NULL THEN NOW() ELSE delivered_at END,
        read_at = CASE WHEN p_status = 'read' AND read_at IS NULL THEN NOW() ELSE read_at END,
        failed_at = CASE WHEN p_status = 'failed' AND failed_at IS NULL THEN NOW() ELSE failed_at END,
        error_code = COALESCE(p_error_code, error_code),
        error_message = COALESCE(p_error_message, error_message),
        updated_at = NOW()
    WHERE wa_message_id = p_wa_message_id;

    RETURN FOUND;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- VIEW: Browse abandonment funnel
-- ============================================
CREATE OR REPLACE VIEW public.v_browse_funnel AS
SELECT
    DATE(started_at) as date,
    COUNT(*) as total_sessions,
    COUNT(*) FILTER (WHERE products_viewed > 0) as viewed_products,
    COUNT(*) FILTER (WHERE reached_cart) as reached_cart,
    COUNT(*) FILTER (WHERE reached_checkout) as reached_checkout,
    COUNT(*) FILTER (WHERE converted) as converted,
    COUNT(*) FILTER (WHERE recovery_case_id IS NOT NULL) as recovery_cases_created,
    ROUND(AVG(intent_score), 1) as avg_intent_score,
    ROUND(AVG(total_duration), 0) as avg_session_duration
FROM public.browse_sessions
WHERE started_at >= CURRENT_DATE - INTERVAL '30 days'
GROUP BY DATE(started_at)
ORDER BY date DESC;

GRANT SELECT ON public.v_browse_funnel TO service_role, authenticated;

-- ============================================
-- VIEW: A/B test summary
-- ============================================
CREATE OR REPLACE VIEW public.v_ab_test_summary AS
SELECT
    t.id as test_id,
    t.test_name,
    t.test_type,
    t.status,
    t.created_at,
    t.concluded_at,
    COUNT(v.id) as variant_count,
    SUM(v.impressions) as total_impressions,
    SUM(v.conversions) as total_conversions,
    ROUND(SUM(v.conversions)::DECIMAL / NULLIF(SUM(v.impressions), 0) * 100, 2) as overall_conversion_rate,
    SUM(v.revenue) as total_revenue,
    MAX(v.conversion_rate) as best_conversion_rate,
    (
        SELECT variant_name FROM public.ab_test_variants
        WHERE test_id = t.id
        ORDER BY conversion_rate DESC
        LIMIT 1
    ) as leading_variant
FROM public.ab_tests t
LEFT JOIN public.ab_test_variants v ON v.test_id = t.id
GROUP BY t.id, t.test_name, t.test_type, t.status, t.created_at, t.concluded_at
ORDER BY t.created_at DESC;

GRANT SELECT ON public.v_ab_test_summary TO service_role, authenticated;

-- ============================================
-- VIEW: WhatsApp performance
-- ============================================
CREATE OR REPLACE VIEW public.v_whatsapp_performance AS
SELECT
    DATE(created_at) as date,
    template_name,
    COUNT(*) as total_sent,
    COUNT(*) FILTER (WHERE status IN ('delivered', 'read')) as delivered,
    COUNT(*) FILTER (WHERE status = 'read') as read,
    COUNT(*) FILTER (WHERE status = 'failed') as failed,
    ROUND(
        COUNT(*) FILTER (WHERE status IN ('delivered', 'read'))::DECIMAL /
        NULLIF(COUNT(*), 0) * 100, 2
    ) as delivery_rate,
    ROUND(
        COUNT(*) FILTER (WHERE status = 'read')::DECIMAL /
        NULLIF(COUNT(*) FILTER (WHERE status IN ('delivered', 'read')), 0) * 100, 2
    ) as read_rate
FROM public.whatsapp_messages
WHERE created_at >= CURRENT_DATE - INTERVAL '30 days'
GROUP BY DATE(created_at), template_name
ORDER BY date DESC, template_name;

GRANT SELECT ON public.v_whatsapp_performance TO service_role, authenticated;

-- ============================================
-- RLS Policies for new tables
-- ============================================
ALTER TABLE public.browse_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.browse_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ab_tests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ab_test_variants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ab_test_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.whatsapp_messages ENABLE ROW LEVEL SECURITY;

-- Browse events policies
CREATE POLICY "Service role has full access to browse_events"
ON public.browse_events FOR ALL
TO service_role
USING (true)
WITH CHECK (true);

-- Browse sessions policies
CREATE POLICY "Service role has full access to browse_sessions"
ON public.browse_sessions FOR ALL
TO service_role
USING (true)
WITH CHECK (true);

-- A/B tests policies
CREATE POLICY "Service role has full access to ab_tests"
ON public.ab_tests FOR ALL
TO service_role
USING (true)
WITH CHECK (true);

CREATE POLICY "Authenticated users can view ab_tests"
ON public.ab_tests FOR SELECT
TO authenticated
USING (true);

-- A/B test variants policies
CREATE POLICY "Service role has full access to ab_test_variants"
ON public.ab_test_variants FOR ALL
TO service_role
USING (true)
WITH CHECK (true);

CREATE POLICY "Authenticated users can view ab_test_variants"
ON public.ab_test_variants FOR SELECT
TO authenticated
USING (true);

-- A/B test assignments policies
CREATE POLICY "Service role has full access to ab_test_assignments"
ON public.ab_test_assignments FOR ALL
TO service_role
USING (true)
WITH CHECK (true);

-- WhatsApp messages policies
CREATE POLICY "Service role has full access to whatsapp_messages"
ON public.whatsapp_messages FOR ALL
TO service_role
USING (true)
WITH CHECK (true);

-- Success message
DO $$
BEGIN
    RAISE NOTICE 'Phase 5 Optimization Features migration completed successfully!';
END $$;
