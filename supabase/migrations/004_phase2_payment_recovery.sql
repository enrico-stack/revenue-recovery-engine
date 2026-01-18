-- Revenue Recovery Engine - Phase 2: Payment Recovery Functions
-- ==============================================================
-- Run this after 003_create_rls_policies.sql

-- ============================================
-- Add Stripe-specific columns to customers
-- ============================================
ALTER TABLE public.customers
ADD COLUMN IF NOT EXISTS stripe_subscription_id TEXT,
ADD COLUMN IF NOT EXISTS subscription_status TEXT CHECK (subscription_status IN ('active', 'past_due', 'canceled', 'unpaid', 'trialing')),
ADD COLUMN IF NOT EXISTS payment_method_last4 TEXT,
ADD COLUMN IF NOT EXISTS payment_method_brand TEXT,
ADD COLUMN IF NOT EXISTS payment_failure_count INTEGER DEFAULT 0;

-- Index for subscription lookups
CREATE INDEX IF NOT EXISTS idx_customers_stripe_subscription
ON public.customers(stripe_subscription_id) WHERE stripe_subscription_id IS NOT NULL;

-- ============================================
-- Add payment-specific columns to recovery_cases
-- ============================================
ALTER TABLE public.recovery_cases
ADD COLUMN IF NOT EXISTS payment_failure_code TEXT,
ADD COLUMN IF NOT EXISTS payment_failure_message TEXT,
ADD COLUMN IF NOT EXISTS payment_retry_count INTEGER DEFAULT 0,
ADD COLUMN IF NOT EXISTS payment_method_update_url TEXT,
ADD COLUMN IF NOT EXISTS is_subscription_failure BOOLEAN DEFAULT FALSE;

-- ============================================
-- FUNCTION: get_payment_failure_cases
-- Returns payment failure cases for processing
-- ============================================
CREATE OR REPLACE FUNCTION public.get_payment_failure_cases(
    p_limit INTEGER DEFAULT 50
)
RETURNS TABLE (
    case_id UUID,
    customer_id UUID,
    customer_email TEXT,
    customer_phone TEXT,
    amount DECIMAL,
    currency TEXT,
    failure_code TEXT,
    failure_message TEXT,
    payment_update_url TEXT,
    is_subscription BOOLEAN,
    current_step INTEGER,
    email_opt_in BOOLEAN,
    sms_opt_in BOOLEAN,
    stripe_customer_id TEXT
) AS $$
BEGIN
    RETURN QUERY
    SELECT
        rc.id as case_id,
        rc.customer_id,
        c.email as customer_email,
        c.phone as customer_phone,
        rc.cart_value as amount,
        rc.cart_currency as currency,
        rc.payment_failure_code as failure_code,
        rc.payment_failure_message as failure_message,
        rc.payment_method_update_url as payment_update_url,
        rc.is_subscription_failure as is_subscription,
        rc.current_step,
        c.email_opt_in,
        c.sms_opt_in,
        c.stripe_customer_id
    FROM public.recovery_cases rc
    JOIN public.customers c ON c.id = rc.customer_id
    WHERE rc.case_type = 'payment_failure'
      AND rc.status = 'active'
      AND rc.next_action_at <= NOW()
      AND rc.expires_at > NOW()
    ORDER BY
        rc.is_subscription_failure DESC,  -- Subscriptions first
        rc.cart_value DESC,
        rc.next_action_at ASC
    LIMIT p_limit;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: update_customer_payment_status
-- Updates customer payment status from Stripe
-- ============================================
CREATE OR REPLACE FUNCTION public.update_customer_payment_status(
    p_stripe_customer_id TEXT,
    p_subscription_status TEXT DEFAULT NULL,
    p_payment_method_last4 TEXT DEFAULT NULL,
    p_payment_method_brand TEXT DEFAULT NULL,
    p_increment_failure_count BOOLEAN DEFAULT FALSE
)
RETURNS JSONB AS $$
DECLARE
    v_customer_id UUID;
BEGIN
    -- Find customer
    SELECT id INTO v_customer_id
    FROM public.customers
    WHERE stripe_customer_id = p_stripe_customer_id;

    IF v_customer_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'error', 'Customer not found'
        );
    END IF;

    -- Update customer
    UPDATE public.customers
    SET
        subscription_status = COALESCE(p_subscription_status, subscription_status),
        payment_method_last4 = COALESCE(p_payment_method_last4, payment_method_last4),
        payment_method_brand = COALESCE(p_payment_method_brand, payment_method_brand),
        payment_failure_count = CASE
            WHEN p_increment_failure_count THEN payment_failure_count + 1
            ELSE payment_failure_count
        END,
        updated_at = NOW()
    WHERE id = v_customer_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'customer_id', v_customer_id
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: create_payment_recovery_case
-- Specialized case creation for payment failures
-- ============================================
CREATE OR REPLACE FUNCTION public.create_payment_recovery_case(
    p_customer_id UUID,
    p_stripe_event_id TEXT,
    p_amount DECIMAL,
    p_currency TEXT,
    p_failure_code TEXT,
    p_failure_message TEXT,
    p_payment_update_url TEXT,
    p_is_subscription BOOLEAN DEFAULT FALSE,
    p_subscription_id TEXT DEFAULT NULL
)
RETURNS JSONB AS $$
DECLARE
    v_existing_case RECORD;
    v_new_case RECORD;
    v_score_result JSONB;
BEGIN
    -- Check for existing active payment failure case
    SELECT * INTO v_existing_case
    FROM public.recovery_cases
    WHERE customer_id = p_customer_id
      AND case_type = 'payment_failure'
      AND status = 'active'
      AND created_at > NOW() - INTERVAL '7 days'
    ORDER BY created_at DESC
    LIMIT 1;

    IF v_existing_case.id IS NOT NULL THEN
        -- Update existing case with new failure
        UPDATE public.recovery_cases
        SET
            payment_retry_count = payment_retry_count + 1,
            payment_failure_code = p_failure_code,
            payment_failure_message = p_failure_message,
            cart_value = p_amount,
            updated_at = NOW()
        WHERE id = v_existing_case.id;

        RETURN jsonb_build_object(
            'success', TRUE,
            'is_update', TRUE,
            'case_id', v_existing_case.id,
            'retry_count', v_existing_case.payment_retry_count + 1,
            'message', 'Updated existing payment failure case'
        );
    END IF;

    -- Calculate recovery score (payment failures have high base score)
    v_score_result := public.calculate_recovery_score(p_customer_id, p_amount, 'payment_failure');

    -- Create new case
    INSERT INTO public.recovery_cases (
        customer_id,
        case_type,
        source_platform,
        source_event_id,
        cart_value,
        cart_currency,
        recovery_score,
        score_factors,
        sequence_type,
        payment_failure_code,
        payment_failure_message,
        payment_method_update_url,
        is_subscription_failure,
        next_action_at,
        expires_at
    )
    VALUES (
        p_customer_id,
        'payment_failure',
        'stripe',
        p_stripe_event_id,
        p_amount,
        p_currency,
        (v_score_result->>'score')::DECIMAL,
        v_score_result->'factors',
        'payment_failure',
        p_failure_code,
        p_failure_message,
        p_payment_update_url,
        p_is_subscription,
        NOW() + INTERVAL '5 minutes',  -- Immediate action
        NOW() + INTERVAL '14 days'      -- Longer expiry for payment issues
    )
    RETURNING * INTO v_new_case;

    -- Update customer failure count
    UPDATE public.customers
    SET payment_failure_count = payment_failure_count + 1
    WHERE id = p_customer_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'is_update', FALSE,
        'case_id', v_new_case.id,
        'sequence_type', 'payment_failure',
        'recovery_score', v_score_result->>'score',
        'next_action_at', v_new_case.next_action_at
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: mark_payment_recovered
-- Records successful payment after recovery
-- ============================================
CREATE OR REPLACE FUNCTION public.mark_payment_recovered(
    p_case_id UUID,
    p_payment_intent_id TEXT,
    p_amount DECIMAL,
    p_recovery_channel TEXT DEFAULT 'email'
)
RETURNS JSONB AS $$
DECLARE
    v_case RECORD;
BEGIN
    -- Update case
    UPDATE public.recovery_cases
    SET
        status = 'recovered',
        recovered_at = NOW(),
        recovered_order_id = p_payment_intent_id,
        recovered_order_value = p_amount,
        recovery_channel = p_recovery_channel
    WHERE id = p_case_id
    RETURNING * INTO v_case;

    IF v_case.id IS NULL THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'error', 'Case not found'
        );
    END IF;

    -- Update customer
    UPDATE public.customers
    SET
        total_recoveries = total_recoveries + 1,
        payment_failure_count = GREATEST(0, payment_failure_count - 1),
        subscription_status = CASE
            WHEN v_case.is_subscription_failure THEN 'active'
            ELSE subscription_status
        END,
        lifetime_value = lifetime_value + p_amount
    WHERE id = v_case.customer_id;

    -- Update daily stats
    INSERT INTO public.daily_revenue_stats (stat_date, recoveries_successful, recovered_revenue)
    VALUES (CURRENT_DATE, 1, p_amount)
    ON CONFLICT (stat_date)
    DO UPDATE SET
        recoveries_successful = daily_revenue_stats.recoveries_successful + 1,
        recovered_revenue = daily_revenue_stats.recovered_revenue + p_amount;

    RETURN jsonb_build_object(
        'success', TRUE,
        'case_id', p_case_id,
        'payment_intent_id', p_payment_intent_id,
        'amount_recovered', p_amount,
        'recovery_channel', p_recovery_channel
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- VIEW: Payment failure summary
-- ============================================
CREATE OR REPLACE VIEW public.v_payment_failure_summary AS
SELECT
    DATE(rc.created_at) as failure_date,
    COUNT(*) as total_failures,
    COUNT(*) FILTER (WHERE rc.is_subscription_failure) as subscription_failures,
    SUM(rc.cart_value) as total_at_risk,
    COUNT(*) FILTER (WHERE rc.status = 'recovered') as recovered,
    SUM(rc.recovered_order_value) FILTER (WHERE rc.status = 'recovered') as recovered_value,
    ROUND(
        (COUNT(*) FILTER (WHERE rc.status = 'recovered')::DECIMAL / NULLIF(COUNT(*), 0)) * 100,
        2
    ) as recovery_rate
FROM public.recovery_cases rc
WHERE rc.case_type = 'payment_failure'
GROUP BY DATE(rc.created_at)
ORDER BY failure_date DESC;

GRANT SELECT ON public.v_payment_failure_summary TO service_role, authenticated;

-- ============================================
-- Trigger: Auto-expire old payment cases
-- ============================================
CREATE OR REPLACE FUNCTION public.expire_old_payment_cases()
RETURNS void AS $$
BEGIN
    UPDATE public.recovery_cases
    SET status = 'expired'
    WHERE case_type = 'payment_failure'
      AND status = 'active'
      AND expires_at < NOW();
END;
$$ LANGUAGE plpgsql;

-- Success message
DO $$
BEGIN
    RAISE NOTICE 'Phase 2 payment recovery functions created successfully!';
END $$;
