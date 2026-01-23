-- Revenue Recovery Engine - Phase 3: AI Features Migration
-- ===========================================================
-- Run this after 004_phase2_payment_recovery.sql

-- ============================================
-- Add AI-specific columns to recovery_cases
-- ============================================
ALTER TABLE public.recovery_cases
ADD COLUMN IF NOT EXISTS sequence_schedule JSONB DEFAULT '{}',
ADD COLUMN IF NOT EXISTS ai_processed_at TIMESTAMPTZ,
ADD COLUMN IF NOT EXISTS ai_model_version TEXT,
ADD COLUMN IF NOT EXISTS ai_confidence TEXT CHECK (ai_confidence IN ('high', 'medium', 'low')),
ADD COLUMN IF NOT EXISTS recommended_strategy TEXT CHECK (recommended_strategy IN ('aggressive', 'standard', 'gentle', 'minimal')),
ADD COLUMN IF NOT EXISTS urgency_level TEXT CHECK (urgency_level IN ('high', 'medium', 'low'));

-- Index for AI processing tracking
CREATE INDEX IF NOT EXISTS idx_recovery_cases_ai_processed
ON public.recovery_cases(ai_processed_at) WHERE ai_processed_at IS NOT NULL;

-- ============================================
-- Add columns for chatbot integration
-- ============================================
ALTER TABLE public.chatbot_sessions
ADD COLUMN IF NOT EXISTS ai_model_used TEXT DEFAULT 'gpt-5-mini',
ADD COLUMN IF NOT EXISTS total_messages INTEGER DEFAULT 0,
ADD COLUMN IF NOT EXISTS discount_codes_issued JSONB DEFAULT '[]',
ADD COLUMN IF NOT EXISTS intents_detected JSONB DEFAULT '[]',
ADD COLUMN IF NOT EXISTS satisfaction_score INTEGER CHECK (satisfaction_score >= 1 AND satisfaction_score <= 5),
ADD COLUMN IF NOT EXISTS resolution_type TEXT CHECK (resolution_type IN ('purchase_completed', 'discount_accepted', 'question_answered', 'escalated', 'abandoned', 'unresolved'));

-- ============================================
-- Add AI scoring history table
-- ============================================
CREATE TABLE IF NOT EXISTS public.ai_scoring_log (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    case_id UUID REFERENCES public.recovery_cases(id) ON DELETE CASCADE,
    customer_id UUID REFERENCES public.customers(id) ON DELETE CASCADE,

    -- Scoring results
    recovery_score DECIMAL(5,2),
    confidence TEXT,
    recommended_strategy TEXT,
    recommended_channels JSONB,
    recommended_discount INTEGER,
    urgency_level TEXT,
    objections_likely JSONB,
    personalization_hints JSONB,
    key_factors JSONB,
    reasoning TEXT,

    -- Processing metadata
    model_used TEXT DEFAULT 'gpt-5-mini',
    processing_time_ms INTEGER,
    tokens_used INTEGER,

    -- Timestamps
    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Index for scoring lookups
CREATE INDEX IF NOT EXISTS idx_ai_scoring_log_case
ON public.ai_scoring_log(case_id);

CREATE INDEX IF NOT EXISTS idx_ai_scoring_log_created
ON public.ai_scoring_log(created_at DESC);

-- ============================================
-- FUNCTION: log_ai_scoring
-- Records AI scoring results for analysis
-- ============================================
CREATE OR REPLACE FUNCTION public.log_ai_scoring(
    p_case_id UUID,
    p_customer_id UUID,
    p_scoring_result JSONB,
    p_model_used TEXT DEFAULT 'gpt-5-mini',
    p_processing_time_ms INTEGER DEFAULT NULL,
    p_tokens_used INTEGER DEFAULT NULL
)
RETURNS UUID AS $$
DECLARE
    v_log_id UUID;
BEGIN
    INSERT INTO public.ai_scoring_log (
        case_id,
        customer_id,
        recovery_score,
        confidence,
        recommended_strategy,
        recommended_channels,
        recommended_discount,
        urgency_level,
        objections_likely,
        personalization_hints,
        key_factors,
        reasoning,
        model_used,
        processing_time_ms,
        tokens_used
    )
    VALUES (
        p_case_id,
        p_customer_id,
        (p_scoring_result->>'recovery_score')::DECIMAL,
        p_scoring_result->>'confidence',
        p_scoring_result->>'recommended_strategy',
        p_scoring_result->'recommended_channels',
        (p_scoring_result->>'recommended_discount')::INTEGER,
        p_scoring_result->>'urgency_level',
        p_scoring_result->'objections_likely',
        p_scoring_result->'personalization_hints',
        p_scoring_result->'key_factors',
        p_scoring_result->>'reasoning',
        p_model_used,
        p_processing_time_ms,
        p_tokens_used
    )
    RETURNING id INTO v_log_id;

    -- Update the recovery case with AI results
    UPDATE public.recovery_cases
    SET
        recovery_score = (p_scoring_result->>'recovery_score')::DECIMAL,
        ai_confidence = p_scoring_result->>'confidence',
        recommended_strategy = p_scoring_result->>'recommended_strategy',
        urgency_level = p_scoring_result->>'urgency_level',
        score_factors = jsonb_build_object(
            'key_factors', p_scoring_result->'key_factors',
            'objections_likely', p_scoring_result->'objections_likely',
            'personalization_hints', p_scoring_result->'personalization_hints'
        ),
        ai_processed_at = NOW(),
        ai_model_version = p_model_used
    WHERE id = p_case_id;

    RETURN v_log_id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: get_chatbot_session_context
-- Returns full context for chatbot conversation
-- ============================================
CREATE OR REPLACE FUNCTION public.get_chatbot_session_context(
    p_session_id TEXT
)
RETURNS JSONB AS $$
DECLARE
    v_session RECORD;
    v_customer RECORD;
    v_case RECORD;
    v_recent_touchpoints JSONB;
BEGIN
    -- Get session
    SELECT * INTO v_session
    FROM public.chatbot_sessions
    WHERE session_id = p_session_id;

    IF v_session.id IS NULL THEN
        RETURN jsonb_build_object('error', 'Session not found');
    END IF;

    -- Get customer
    SELECT * INTO v_customer
    FROM public.customers
    WHERE id = v_session.customer_id;

    -- Get recovery case
    SELECT * INTO v_case
    FROM public.recovery_cases
    WHERE id = v_session.case_id;

    -- Get recent touchpoints
    SELECT jsonb_agg(tp ORDER BY tp.created_at DESC)
    INTO v_recent_touchpoints
    FROM (
        SELECT channel, action_type, created_at
        FROM public.touchpoints
        WHERE customer_id = v_session.customer_id
        ORDER BY created_at DESC
        LIMIT 10
    ) tp;

    RETURN jsonb_build_object(
        'session', jsonb_build_object(
            'id', v_session.id,
            'session_id', v_session.session_id,
            'status', v_session.status,
            'conversation_log', v_session.conversation_log::JSONB,
            'total_messages', v_session.total_messages,
            'escalated_at', v_session.escalated_at
        ),
        'customer', CASE WHEN v_customer.id IS NOT NULL THEN jsonb_build_object(
            'id', v_customer.id,
            'name', COALESCE(v_customer.full_name, v_customer.first_name, 'Customer'),
            'email', v_customer.email,
            'tier', v_customer.customer_tier,
            'total_orders', v_customer.total_orders,
            'lifetime_value', v_customer.lifetime_value
        ) ELSE NULL END,
        'recovery_case', CASE WHEN v_case.id IS NOT NULL THEN jsonb_build_object(
            'id', v_case.id,
            'type', v_case.case_type,
            'cart_value', v_case.cart_value,
            'cart_currency', v_case.cart_currency,
            'cart_items', v_case.cart_items::JSONB,
            'recovery_score', v_case.recovery_score,
            'current_discount', v_case.current_discount_percent,
            'max_discount', v_case.max_discount_allowed,
            'abandoned_url', v_case.abandoned_url
        ) ELSE NULL END,
        'recent_touchpoints', COALESCE(v_recent_touchpoints, '[]'::JSONB)
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: update_chatbot_session
-- Updates session after each message exchange
-- ============================================
CREATE OR REPLACE FUNCTION public.update_chatbot_session(
    p_session_id TEXT,
    p_user_message TEXT,
    p_assistant_response TEXT,
    p_intent_detected TEXT DEFAULT NULL,
    p_discount_code TEXT DEFAULT NULL,
    p_action_taken TEXT DEFAULT 'response_sent'
)
RETURNS JSONB AS $$
DECLARE
    v_session RECORD;
    v_conversation_log JSONB;
    v_intents JSONB;
    v_discounts JSONB;
BEGIN
    -- Get current session
    SELECT * INTO v_session
    FROM public.chatbot_sessions
    WHERE session_id = p_session_id;

    IF v_session.id IS NULL THEN
        RETURN jsonb_build_object('error', 'Session not found');
    END IF;

    -- Build updated conversation log
    v_conversation_log := COALESCE(v_session.conversation_log::JSONB, '[]'::JSONB);
    v_conversation_log := v_conversation_log || jsonb_build_array(
        jsonb_build_object(
            'role', 'user',
            'content', p_user_message,
            'timestamp', NOW()
        ),
        jsonb_build_object(
            'role', 'assistant',
            'content', p_assistant_response,
            'action', p_action_taken,
            'timestamp', NOW()
        )
    );

    -- Update intents if provided
    v_intents := COALESCE(v_session.intents_detected, '[]'::JSONB);
    IF p_intent_detected IS NOT NULL THEN
        v_intents := v_intents || to_jsonb(p_intent_detected);
    END IF;

    -- Update discount codes if provided
    v_discounts := COALESCE(v_session.discount_codes_issued, '[]'::JSONB);
    IF p_discount_code IS NOT NULL THEN
        v_discounts := v_discounts || to_jsonb(p_discount_code);
    END IF;

    -- Update session
    UPDATE public.chatbot_sessions
    SET
        conversation_log = v_conversation_log::TEXT,
        total_messages = total_messages + 2,
        intents_detected = v_intents,
        discount_codes_issued = v_discounts,
        updated_at = NOW()
    WHERE session_id = p_session_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'total_messages', v_session.total_messages + 2
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: close_chatbot_session
-- Closes a session with resolution type
-- ============================================
CREATE OR REPLACE FUNCTION public.close_chatbot_session(
    p_session_id TEXT,
    p_resolution_type TEXT,
    p_satisfaction_score INTEGER DEFAULT NULL
)
RETURNS JSONB AS $$
BEGIN
    UPDATE public.chatbot_sessions
    SET
        status = 'closed',
        resolution_type = p_resolution_type,
        satisfaction_score = p_satisfaction_score,
        ended_at = NOW(),
        updated_at = NOW()
    WHERE session_id = p_session_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'resolution_type', p_resolution_type
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- VIEW: AI Scoring Analytics
-- ============================================
CREATE OR REPLACE VIEW public.v_ai_scoring_analytics AS
SELECT
    DATE(created_at) as scoring_date,
    COUNT(*) as total_scored,
    ROUND(AVG(recovery_score), 2) as avg_score,
    COUNT(*) FILTER (WHERE confidence = 'high') as high_confidence,
    COUNT(*) FILTER (WHERE confidence = 'medium') as medium_confidence,
    COUNT(*) FILTER (WHERE confidence = 'low') as low_confidence,
    COUNT(*) FILTER (WHERE recommended_strategy = 'aggressive') as aggressive_strategy,
    COUNT(*) FILTER (WHERE recommended_strategy = 'standard') as standard_strategy,
    COUNT(*) FILTER (WHERE recommended_strategy = 'gentle') as gentle_strategy,
    ROUND(AVG(processing_time_ms), 0) as avg_processing_ms,
    SUM(tokens_used) as total_tokens
FROM public.ai_scoring_log
GROUP BY DATE(created_at)
ORDER BY scoring_date DESC;

GRANT SELECT ON public.v_ai_scoring_analytics TO service_role, authenticated;

-- ============================================
-- VIEW: Chatbot Session Analytics
-- ============================================
CREATE OR REPLACE VIEW public.v_chatbot_analytics AS
SELECT
    DATE(cs.created_at) as session_date,
    COUNT(*) as total_sessions,
    COUNT(*) FILTER (WHERE cs.status = 'closed') as closed_sessions,
    COUNT(*) FILTER (WHERE cs.status = 'escalated') as escalated_sessions,
    COUNT(*) FILTER (WHERE cs.resolution_type = 'purchase_completed') as purchases,
    COUNT(*) FILTER (WHERE cs.resolution_type = 'discount_accepted') as discount_conversions,
    ROUND(AVG(cs.total_messages), 1) as avg_messages,
    ROUND(AVG(cs.satisfaction_score), 2) as avg_satisfaction,
    COUNT(DISTINCT cs.customer_id) as unique_customers,
    SUM(jsonb_array_length(cs.discount_codes_issued)) as discounts_issued
FROM public.chatbot_sessions cs
GROUP BY DATE(cs.created_at)
ORDER BY session_date DESC;

GRANT SELECT ON public.v_chatbot_analytics TO service_role, authenticated;

-- ============================================
-- RLS Policies for new table
-- ============================================
ALTER TABLE public.ai_scoring_log ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Service role has full access to ai_scoring_log"
ON public.ai_scoring_log FOR ALL
TO service_role
USING (true)
WITH CHECK (true);

CREATE POLICY "Authenticated users can view ai_scoring_log"
ON public.ai_scoring_log FOR SELECT
TO authenticated
USING (true);

-- ============================================
-- Update calculate_recovery_score for AI integration
-- ============================================
CREATE OR REPLACE FUNCTION public.calculate_recovery_score(
    p_customer_id UUID,
    p_cart_value DECIMAL,
    p_case_type TEXT DEFAULT 'abandoned_cart'
)
RETURNS JSONB AS $$
DECLARE
    v_customer RECORD;
    v_base_score DECIMAL := 50;
    v_final_score DECIMAL;
    v_factors JSONB := '[]'::JSONB;
BEGIN
    -- Get customer data
    SELECT * INTO v_customer
    FROM public.customers
    WHERE id = p_customer_id;

    -- Base score by case type
    IF p_case_type = 'payment_failure' THEN
        v_base_score := 75;  -- Payment failures have high intent
        v_factors := v_factors || '["payment_failure_high_intent"]'::JSONB;
    ELSIF p_case_type = 'abandoned_cart' THEN
        v_base_score := 50;
    ELSIF p_case_type = 'browse_abandonment' THEN
        v_base_score := 25;
        v_factors := v_factors || '["browse_only_low_intent"]'::JSONB;
    END IF;

    -- Customer history adjustments
    IF v_customer.id IS NOT NULL THEN
        -- Previous orders boost
        IF v_customer.total_orders > 0 THEN
            v_base_score := v_base_score + LEAST(v_customer.total_orders * 3, 15);
            v_factors := v_factors || '["returning_customer"]'::JSONB;
        END IF;

        -- Previous recoveries (they respond to outreach)
        IF v_customer.total_recoveries > 0 THEN
            v_base_score := v_base_score + 10;
            v_factors := v_factors || '["previous_recovery_success"]'::JSONB;
        END IF;

        -- VIP/Platinum tier boost
        IF v_customer.customer_tier IN ('vip', 'platinum') THEN
            v_base_score := v_base_score + 10;
            v_factors := v_factors || '["high_value_customer"]'::JSONB;
        END IF;

        -- Email opt-in (can contact)
        IF v_customer.email_opt_in THEN
            v_base_score := v_base_score + 5;
            v_factors := v_factors || '["email_contactable"]'::JSONB;
        END IF;

        -- SMS opt-in (additional channel)
        IF v_customer.sms_opt_in THEN
            v_base_score := v_base_score + 5;
            v_factors := v_factors || '["sms_contactable"]'::JSONB;
        END IF;
    END IF;

    -- Cart value adjustments
    IF p_cart_value >= 500 THEN
        v_base_score := v_base_score + 10;
        v_factors := v_factors || '["high_value_cart"]'::JSONB;
    ELSIF p_cart_value >= 200 THEN
        v_base_score := v_base_score + 5;
        v_factors := v_factors || '["medium_value_cart"]'::JSONB;
    ELSIF p_cart_value < 30 THEN
        v_base_score := v_base_score - 10;
        v_factors := v_factors || '["low_value_cart"]'::JSONB;
    END IF;

    -- Cap score at 0-100
    v_final_score := GREATEST(0, LEAST(100, v_base_score));

    RETURN jsonb_build_object(
        'score', v_final_score,
        'factors', v_factors,
        'source', 'rule_based',
        'note', 'Use AI scoring engine for enhanced analysis'
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Success message
DO $$
BEGIN
    RAISE NOTICE 'Phase 3 AI features migration completed successfully!';
END $$;
