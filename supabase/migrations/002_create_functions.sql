-- Revenue Recovery Engine - Database Functions
-- =============================================
-- Run this after 001_create_core_tables.sql

-- ============================================
-- FUNCTION: should_contact_customer
-- Prevents over-communication (max contacts per channel per day)
-- ============================================
CREATE OR REPLACE FUNCTION public.should_contact_customer(
    p_customer_id UUID,
    p_channel TEXT,
    p_max_per_day INTEGER DEFAULT 3,
    p_min_hours_between INTEGER DEFAULT 4
)
RETURNS JSONB AS $$
DECLARE
    v_count_today INTEGER;
    v_last_contact TIMESTAMPTZ;
    v_hours_since_last NUMERIC;
    v_can_contact BOOLEAN;
    v_reason TEXT;
BEGIN
    -- Count contacts in last 24 hours for this channel
    SELECT COUNT(*), MAX(sent_at)
    INTO v_count_today, v_last_contact
    FROM public.touchpoints
    WHERE customer_id = p_customer_id
      AND channel = p_channel
      AND sent_at > NOW() - INTERVAL '24 hours'
      AND status IN ('sent', 'delivered', 'opened', 'clicked');

    -- Calculate hours since last contact
    IF v_last_contact IS NOT NULL THEN
        v_hours_since_last := EXTRACT(EPOCH FROM (NOW() - v_last_contact)) / 3600;
    ELSE
        v_hours_since_last := NULL;
    END IF;

    -- Determine if we can contact
    IF v_count_today >= p_max_per_day THEN
        v_can_contact := FALSE;
        v_reason := format('Max daily limit reached (%s/%s)', v_count_today, p_max_per_day);
    ELSIF v_hours_since_last IS NOT NULL AND v_hours_since_last < p_min_hours_between THEN
        v_can_contact := FALSE;
        v_reason := format('Too soon since last contact (%.1f hours < %s hours)', v_hours_since_last, p_min_hours_between);
    ELSE
        v_can_contact := TRUE;
        v_reason := 'OK to contact';
    END IF;

    RETURN jsonb_build_object(
        'can_contact', v_can_contact,
        'reason', v_reason,
        'contacts_today', v_count_today,
        'max_per_day', p_max_per_day,
        'hours_since_last', v_hours_since_last,
        'min_hours_between', p_min_hours_between,
        'last_contact_at', v_last_contact
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: calculate_recovery_score
-- AI-assisted recovery probability scoring
-- Returns 0-100 score with factor breakdown
-- ============================================
CREATE OR REPLACE FUNCTION public.calculate_recovery_score(
    p_customer_id UUID,
    p_cart_value DECIMAL,
    p_case_type TEXT DEFAULT 'abandoned_cart'
)
RETURNS JSONB AS $$
DECLARE
    v_customer RECORD;
    v_score DECIMAL := 50;  -- Base score
    v_factors JSONB := '{}';
    v_previous_recoveries INTEGER;
    v_previous_abandons INTEGER;
    v_hours_since_abandon NUMERIC;
    v_engagement_score DECIMAL;
BEGIN
    -- Get customer data
    SELECT * INTO v_customer
    FROM public.customers
    WHERE id = p_customer_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object(
            'score', 50,
            'factors', jsonb_build_object('error', 'Customer not found'),
            'confidence', 'low'
        );
    END IF;

    -- Factor 1: Customer tier (+10 to +25)
    CASE v_customer.tier
        WHEN 'vip' THEN
            v_score := v_score + 25;
            v_factors := v_factors || jsonb_build_object('tier_bonus', 25);
        WHEN 'premium' THEN
            v_score := v_score + 15;
            v_factors := v_factors || jsonb_build_object('tier_bonus', 15);
        ELSE
            v_score := v_score + 5;
            v_factors := v_factors || jsonb_build_object('tier_bonus', 5);
    END CASE;

    -- Factor 2: Previous recovery success rate
    SELECT
        COUNT(*) FILTER (WHERE status = 'recovered'),
        COUNT(*)
    INTO v_previous_recoveries, v_previous_abandons
    FROM public.recovery_cases
    WHERE customer_id = p_customer_id
      AND id != COALESCE(NULL::UUID, id);  -- Exclude current case if exists

    IF v_previous_abandons > 0 THEN
        v_engagement_score := (v_previous_recoveries::DECIMAL / v_previous_abandons) * 20;
        v_score := v_score + LEAST(v_engagement_score, 20);
        v_factors := v_factors || jsonb_build_object(
            'recovery_history', jsonb_build_object(
                'previous_recoveries', v_previous_recoveries,
                'previous_abandons', v_previous_abandons,
                'score_added', ROUND(LEAST(v_engagement_score, 20), 1)
            )
        );
    END IF;

    -- Factor 3: Cart value (higher value = higher score, but capped)
    IF p_cart_value >= 500 THEN
        v_score := v_score + 15;
        v_factors := v_factors || jsonb_build_object('cart_value_bonus', 15);
    ELSIF p_cart_value >= 200 THEN
        v_score := v_score + 10;
        v_factors := v_factors || jsonb_build_object('cart_value_bonus', 10);
    ELSIF p_cart_value >= 100 THEN
        v_score := v_score + 5;
        v_factors := v_factors || jsonb_build_object('cart_value_bonus', 5);
    ELSE
        v_factors := v_factors || jsonb_build_object('cart_value_bonus', 0);
    END IF;

    -- Factor 4: Total orders (repeat customer bonus)
    IF v_customer.total_orders >= 5 THEN
        v_score := v_score + 15;
        v_factors := v_factors || jsonb_build_object('repeat_customer_bonus', 15);
    ELSIF v_customer.total_orders >= 2 THEN
        v_score := v_score + 10;
        v_factors := v_factors || jsonb_build_object('repeat_customer_bonus', 10);
    ELSIF v_customer.total_orders = 1 THEN
        v_score := v_score + 5;
        v_factors := v_factors || jsonb_build_object('repeat_customer_bonus', 5);
    ELSE
        -- First time customer, slight penalty
        v_score := v_score - 5;
        v_factors := v_factors || jsonb_build_object('first_time_penalty', -5);
    END IF;

    -- Factor 5: Communication opt-ins
    IF v_customer.email_opt_in AND v_customer.sms_opt_in THEN
        v_score := v_score + 10;
        v_factors := v_factors || jsonb_build_object('multi_channel_bonus', 10);
    ELSIF v_customer.email_opt_in OR v_customer.sms_opt_in THEN
        v_score := v_score + 5;
        v_factors := v_factors || jsonb_build_object('single_channel_bonus', 5);
    END IF;

    -- Factor 6: Case type adjustment
    CASE p_case_type
        WHEN 'payment_failure' THEN
            -- Payment failures usually have high intent
            v_score := v_score + 15;
            v_factors := v_factors || jsonb_build_object('case_type_bonus', 15);
        WHEN 'abandoned_cart' THEN
            v_factors := v_factors || jsonb_build_object('case_type_bonus', 0);
        WHEN 'browse_abandonment' THEN
            -- Lower intent for browse abandonment
            v_score := v_score - 10;
            v_factors := v_factors || jsonb_build_object('case_type_penalty', -10);
    END CASE;

    -- Ensure score is between 0 and 100
    v_score := GREATEST(0, LEAST(100, v_score));

    RETURN jsonb_build_object(
        'score', ROUND(v_score, 1),
        'factors', v_factors,
        'confidence', CASE
            WHEN v_customer.total_orders >= 3 THEN 'high'
            WHEN v_customer.total_orders >= 1 THEN 'medium'
            ELSE 'low'
        END,
        'recommended_sequence', CASE
            WHEN v_score >= 80 THEN 'aggressive'
            WHEN v_score >= 60 THEN 'standard'
            WHEN v_score >= 40 THEN 'gentle'
            ELSE 'minimal'
        END
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: find_or_create_customer
-- Unified customer lookup/creation
-- ============================================
CREATE OR REPLACE FUNCTION public.find_or_create_customer(
    p_email TEXT DEFAULT NULL,
    p_phone TEXT DEFAULT NULL,
    p_first_name TEXT DEFAULT NULL,
    p_last_name TEXT DEFAULT NULL,
    p_shopify_id TEXT DEFAULT NULL,
    p_woocommerce_id TEXT DEFAULT NULL,
    p_stripe_id TEXT DEFAULT NULL
)
RETURNS JSONB AS $$
DECLARE
    v_customer_id UUID;
    v_customer RECORD;
    v_is_new BOOLEAN := FALSE;
BEGIN
    -- Validate input
    IF p_email IS NULL AND p_phone IS NULL AND
       p_shopify_id IS NULL AND p_woocommerce_id IS NULL AND p_stripe_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'error', 'At least one identifier required (email, phone, or platform ID)'
        );
    END IF;

    -- Try to find existing customer by platform IDs first (most reliable)
    IF p_shopify_id IS NOT NULL THEN
        SELECT id INTO v_customer_id FROM public.customers
        WHERE shopify_customer_id = p_shopify_id LIMIT 1;
    END IF;

    IF v_customer_id IS NULL AND p_woocommerce_id IS NOT NULL THEN
        SELECT id INTO v_customer_id FROM public.customers
        WHERE woocommerce_customer_id = p_woocommerce_id LIMIT 1;
    END IF;

    IF v_customer_id IS NULL AND p_stripe_id IS NOT NULL THEN
        SELECT id INTO v_customer_id FROM public.customers
        WHERE stripe_customer_id = p_stripe_id LIMIT 1;
    END IF;

    -- Try email match
    IF v_customer_id IS NULL AND p_email IS NOT NULL THEN
        SELECT id INTO v_customer_id FROM public.customers
        WHERE LOWER(email) = LOWER(p_email) LIMIT 1;
    END IF;

    -- Try phone match
    IF v_customer_id IS NULL AND p_phone IS NOT NULL THEN
        SELECT id INTO v_customer_id FROM public.customers
        WHERE phone = p_phone LIMIT 1;
    END IF;

    -- Create new customer if not found
    IF v_customer_id IS NULL THEN
        INSERT INTO public.customers (
            email, phone, first_name, last_name,
            shopify_customer_id, woocommerce_customer_id, stripe_customer_id
        )
        VALUES (
            LOWER(p_email), p_phone, p_first_name, p_last_name,
            p_shopify_id, p_woocommerce_id, p_stripe_id
        )
        RETURNING id INTO v_customer_id;

        v_is_new := TRUE;
    ELSE
        -- Update existing customer with any new identifiers
        UPDATE public.customers
        SET
            shopify_customer_id = COALESCE(shopify_customer_id, p_shopify_id),
            woocommerce_customer_id = COALESCE(woocommerce_customer_id, p_woocommerce_id),
            stripe_customer_id = COALESCE(stripe_customer_id, p_stripe_id),
            first_name = COALESCE(first_name, p_first_name),
            last_name = COALESCE(last_name, p_last_name),
            phone = COALESCE(phone, p_phone),
            last_seen_at = NOW()
        WHERE id = v_customer_id;
    END IF;

    -- Fetch full customer record
    SELECT * INTO v_customer FROM public.customers WHERE id = v_customer_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'is_new', v_is_new,
        'customer_id', v_customer_id,
        'customer', row_to_json(v_customer)
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: create_recovery_case
-- Creates a new recovery case with deduplication
-- ============================================
CREATE OR REPLACE FUNCTION public.create_recovery_case(
    p_customer_id UUID,
    p_case_type TEXT,
    p_source_platform TEXT,
    p_source_event_id TEXT,
    p_cart_data JSONB,
    p_cart_value DECIMAL,
    p_cart_currency TEXT DEFAULT 'EUR'
)
RETURNS JSONB AS $$
DECLARE
    v_existing_case RECORD;
    v_new_case RECORD;
    v_sequence_type TEXT;
    v_score_result JSONB;
    v_is_vip BOOLEAN;
BEGIN
    -- Check for existing active case for same event
    SELECT * INTO v_existing_case
    FROM public.recovery_cases
    WHERE customer_id = p_customer_id
      AND source_event_id = p_source_event_id
      AND status = 'active'
    LIMIT 1;

    IF v_existing_case.id IS NOT NULL THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'reason', 'duplicate',
            'existing_case_id', v_existing_case.id,
            'message', 'Active recovery case already exists for this event'
        );
    END IF;

    -- Check for any active case from last 24 hours (prevent spam)
    SELECT * INTO v_existing_case
    FROM public.recovery_cases
    WHERE customer_id = p_customer_id
      AND case_type = p_case_type
      AND status = 'active'
      AND created_at > NOW() - INTERVAL '24 hours'
    ORDER BY created_at DESC
    LIMIT 1;

    IF v_existing_case.id IS NOT NULL THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'reason', 'rate_limited',
            'existing_case_id', v_existing_case.id,
            'message', 'Customer has an active recovery case from the last 24 hours'
        );
    END IF;

    -- Calculate recovery score
    v_score_result := public.calculate_recovery_score(p_customer_id, p_cart_value, p_case_type);

    -- Determine sequence type
    v_is_vip := (SELECT tier IN ('vip', 'premium') FROM public.customers WHERE id = p_customer_id);

    IF p_case_type = 'payment_failure' THEN
        v_sequence_type := 'payment_failure';
    ELSIF p_cart_value >= 500 OR v_is_vip THEN
        v_sequence_type := 'vip';
    ELSIF p_case_type = 'browse_abandonment' THEN
        v_sequence_type := 'browse';
    ELSE
        v_sequence_type := 'standard';
    END IF;

    -- Create the recovery case
    INSERT INTO public.recovery_cases (
        customer_id,
        case_type,
        source_platform,
        source_event_id,
        cart_data,
        cart_value,
        cart_currency,
        recovery_score,
        score_factors,
        sequence_type,
        next_action_at,
        expires_at
    )
    VALUES (
        p_customer_id,
        p_case_type,
        p_source_platform,
        p_source_event_id,
        p_cart_data,
        p_cart_value,
        p_cart_currency,
        (v_score_result->>'score')::DECIMAL,
        v_score_result->'factors',
        v_sequence_type,
        CASE v_sequence_type
            WHEN 'vip' THEN NOW() + INTERVAL '30 minutes'
            WHEN 'payment_failure' THEN NOW() + INTERVAL '5 minutes'
            ELSE NOW() + INTERVAL '1 hour'
        END,
        NOW() + INTERVAL '7 days'
    )
    RETURNING * INTO v_new_case;

    RETURN jsonb_build_object(
        'success', TRUE,
        'case_id', v_new_case.id,
        'sequence_type', v_sequence_type,
        'recovery_score', v_score_result->>'score',
        'next_action_at', v_new_case.next_action_at,
        'case', row_to_json(v_new_case)
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: get_pending_recovery_actions
-- Returns cases ready for next action
-- ============================================
CREATE OR REPLACE FUNCTION public.get_pending_recovery_actions(
    p_limit INTEGER DEFAULT 50
)
RETURNS TABLE (
    case_id UUID,
    customer_id UUID,
    customer_email TEXT,
    customer_phone TEXT,
    case_type TEXT,
    sequence_type TEXT,
    current_step INTEGER,
    cart_value DECIMAL,
    cart_data JSONB,
    recovery_score DECIMAL,
    email_opt_in BOOLEAN,
    sms_opt_in BOOLEAN,
    whatsapp_opt_in BOOLEAN
) AS $$
BEGIN
    RETURN QUERY
    SELECT
        rc.id as case_id,
        rc.customer_id,
        c.email as customer_email,
        c.phone as customer_phone,
        rc.case_type,
        rc.sequence_type,
        rc.current_step,
        rc.cart_value,
        rc.cart_data,
        rc.recovery_score,
        c.email_opt_in,
        c.sms_opt_in,
        c.whatsapp_opt_in
    FROM public.recovery_cases rc
    JOIN public.customers c ON c.id = rc.customer_id
    WHERE rc.status = 'active'
      AND rc.next_action_at <= NOW()
      AND rc.expires_at > NOW()
    ORDER BY
        CASE rc.sequence_type WHEN 'vip' THEN 0 ELSE 1 END,
        rc.cart_value DESC,
        rc.next_action_at ASC
    LIMIT p_limit;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: record_touchpoint
-- Logs a communication attempt
-- ============================================
CREATE OR REPLACE FUNCTION public.record_touchpoint(
    p_case_id UUID,
    p_channel TEXT,
    p_message_type TEXT,
    p_subject TEXT DEFAULT NULL,
    p_content_preview TEXT DEFAULT NULL,
    p_discount_code TEXT DEFAULT NULL,
    p_discount_percent INTEGER DEFAULT NULL,
    p_external_message_id TEXT DEFAULT NULL,
    p_template_id TEXT DEFAULT NULL
)
RETURNS JSONB AS $$
DECLARE
    v_customer_id UUID;
    v_touchpoint_id UUID;
    v_can_contact JSONB;
BEGIN
    -- Get customer_id from case
    SELECT customer_id INTO v_customer_id
    FROM public.recovery_cases
    WHERE id = p_case_id;

    IF v_customer_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'error', 'Recovery case not found'
        );
    END IF;

    -- Check if we should contact
    v_can_contact := public.should_contact_customer(v_customer_id, p_channel);

    IF NOT (v_can_contact->>'can_contact')::BOOLEAN THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'error', 'Contact limit reached',
            'details', v_can_contact
        );
    END IF;

    -- Create touchpoint
    INSERT INTO public.touchpoints (
        recovery_case_id,
        customer_id,
        channel,
        message_type,
        subject,
        content_preview,
        discount_code,
        discount_percent,
        external_message_id,
        template_id,
        status,
        sent_at
    )
    VALUES (
        p_case_id,
        v_customer_id,
        p_channel,
        p_message_type,
        p_subject,
        p_content_preview,
        p_discount_code,
        p_discount_percent,
        p_external_message_id,
        p_template_id,
        'sent',
        NOW()
    )
    RETURNING id INTO v_touchpoint_id;

    -- Update recovery case
    UPDATE public.recovery_cases
    SET
        last_contacted_at = NOW(),
        current_step = current_step + 1,
        current_discount_percent = COALESCE(p_discount_percent, current_discount_percent)
    WHERE id = p_case_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'touchpoint_id', v_touchpoint_id,
        'channel', p_channel,
        'message_type', p_message_type
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: mark_case_recovered
-- Records successful recovery
-- ============================================
CREATE OR REPLACE FUNCTION public.mark_case_recovered(
    p_case_id UUID,
    p_order_id TEXT,
    p_order_value DECIMAL,
    p_recovery_channel TEXT DEFAULT NULL
)
RETURNS JSONB AS $$
DECLARE
    v_case RECORD;
    v_customer_id UUID;
BEGIN
    -- Get and update case
    UPDATE public.recovery_cases
    SET
        status = 'recovered',
        recovered_at = NOW(),
        recovered_order_id = p_order_id,
        recovered_order_value = p_order_value,
        recovery_channel = COALESCE(p_recovery_channel, (
            SELECT channel
            FROM public.touchpoints
            WHERE recovery_case_id = p_case_id
            ORDER BY clicked_at DESC NULLS LAST, sent_at DESC
            LIMIT 1
        ))
    WHERE id = p_case_id
    RETURNING * INTO v_case;

    IF v_case.id IS NULL THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'error', 'Case not found'
        );
    END IF;

    -- Update customer stats
    UPDATE public.customers
    SET
        total_recoveries = total_recoveries + 1,
        last_order_at = NOW(),
        lifetime_value = lifetime_value + p_order_value
    WHERE id = v_case.customer_id;

    -- Update daily stats
    INSERT INTO public.daily_revenue_stats (stat_date, recoveries_successful, recovered_revenue)
    VALUES (CURRENT_DATE, 1, p_order_value)
    ON CONFLICT (stat_date)
    DO UPDATE SET
        recoveries_successful = daily_revenue_stats.recoveries_successful + 1,
        recovered_revenue = daily_revenue_stats.recovered_revenue + p_order_value;

    RETURN jsonb_build_object(
        'success', TRUE,
        'case_id', p_case_id,
        'order_id', p_order_id,
        'order_value', p_order_value,
        'recovery_channel', v_case.recovery_channel
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: generate_discount_code
-- Creates unique discount code
-- ============================================
CREATE OR REPLACE FUNCTION public.generate_discount_code(
    p_case_id UUID,
    p_discount_percent INTEGER,
    p_platform TEXT DEFAULT 'both',
    p_valid_days INTEGER DEFAULT 7
)
RETURNS JSONB AS $$
DECLARE
    v_customer_id UUID;
    v_code TEXT;
    v_discount_id UUID;
BEGIN
    -- Get customer_id
    SELECT customer_id INTO v_customer_id
    FROM public.recovery_cases
    WHERE id = p_case_id;

    IF v_customer_id IS NULL THEN
        RETURN jsonb_build_object(
            'success', FALSE,
            'error', 'Case not found'
        );
    END IF;

    -- Generate unique code
    v_code := 'RR' || UPPER(SUBSTRING(MD5(p_case_id::TEXT || NOW()::TEXT) FROM 1 FOR 8));

    -- Create discount code record
    INSERT INTO public.discount_codes (
        recovery_case_id,
        customer_id,
        code,
        platform,
        discount_type,
        discount_value,
        valid_until
    )
    VALUES (
        p_case_id,
        v_customer_id,
        v_code,
        p_platform,
        'percentage',
        p_discount_percent,
        NOW() + (p_valid_days || ' days')::INTERVAL
    )
    RETURNING id INTO v_discount_id;

    RETURN jsonb_build_object(
        'success', TRUE,
        'discount_id', v_discount_id,
        'code', v_code,
        'discount_percent', p_discount_percent,
        'valid_until', NOW() + (p_valid_days || ' days')::INTERVAL
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Success message
DO $$
BEGIN
    RAISE NOTICE 'Revenue Recovery Engine functions created successfully!';
END $$;
