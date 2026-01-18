-- Revenue Recovery Engine - Phase 4: VIP & Analytics Migration
-- ============================================================
-- Run this after 005_phase3_ai_features.sql

-- ============================================
-- Add VIP-specific columns to recovery_cases
-- ============================================
ALTER TABLE public.recovery_cases
ADD COLUMN IF NOT EXISTS is_vip_case BOOLEAN DEFAULT FALSE,
ADD COLUMN IF NOT EXISTS vip_reason TEXT,
ADD COLUMN IF NOT EXISTS vip_alerted_at TIMESTAMPTZ,
ADD COLUMN IF NOT EXISTS manual_followup_at TIMESTAMPTZ,
ADD COLUMN IF NOT EXISTS manual_followup_by TEXT;

-- Index for VIP case lookups
CREATE INDEX IF NOT EXISTS idx_recovery_cases_vip
ON public.recovery_cases(is_vip_case, status) WHERE is_vip_case = TRUE;

-- ============================================
-- VIP Alerts Table
-- ============================================
CREATE TABLE IF NOT EXISTS public.vip_alerts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    case_id UUID REFERENCES public.recovery_cases(id) ON DELETE CASCADE,
    customer_id UUID REFERENCES public.customers(id) ON DELETE CASCADE,

    alert_type TEXT NOT NULL CHECK (alert_type IN (
        'vip_abandonment',
        'vip_recovered',
        'vip_escalation',
        'high_value_cart',
        'vip_no_response',
        'payment_failure_vip'
    )),

    cart_value DECIMAL(10,2),
    cart_currency TEXT DEFAULT 'EUR',

    slack_sent BOOLEAN DEFAULT FALSE,
    email_sent BOOLEAN DEFAULT FALSE,

    acknowledged_at TIMESTAMPTZ,
    acknowledged_by TEXT,

    metadata JSONB DEFAULT '{}',

    created_at TIMESTAMPTZ DEFAULT NOW()
);

-- Indexes for VIP alerts
CREATE INDEX IF NOT EXISTS idx_vip_alerts_case ON public.vip_alerts(case_id);
CREATE INDEX IF NOT EXISTS idx_vip_alerts_created ON public.vip_alerts(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_vip_alerts_type ON public.vip_alerts(alert_type);

-- ============================================
-- Monthly Revenue Stats Table
-- ============================================
CREATE TABLE IF NOT EXISTS public.monthly_revenue_stats (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    stat_month DATE NOT NULL UNIQUE,

    -- Cart metrics
    total_carts_abandoned INTEGER DEFAULT 0,
    total_carts_value DECIMAL(12,2) DEFAULT 0,

    -- Recovery metrics
    total_recoveries INTEGER DEFAULT 0,
    total_recovered_revenue DECIMAL(12,2) DEFAULT 0,
    avg_recovery_rate DECIMAL(5,2) DEFAULT 0,

    -- Channel metrics
    total_emails_sent INTEGER DEFAULT 0,
    avg_email_open_rate DECIMAL(5,2) DEFAULT 0,
    total_sms_sent INTEGER DEFAULT 0,

    -- VIP metrics
    total_vip_cases INTEGER DEFAULT 0,
    vip_recovered_revenue DECIMAL(12,2) DEFAULT 0,

    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Index for monthly stats
CREATE INDEX IF NOT EXISTS idx_monthly_stats_month ON public.monthly_revenue_stats(stat_month DESC);

-- ============================================
-- Add more columns to daily_revenue_stats
-- ============================================
ALTER TABLE public.daily_revenue_stats
ADD COLUMN IF NOT EXISTS vip_cases_created INTEGER DEFAULT 0,
ADD COLUMN IF NOT EXISTS vip_recovered_revenue DECIMAL(10,2) DEFAULT 0,
ADD COLUMN IF NOT EXISTS chatbot_sessions INTEGER DEFAULT 0,
ADD COLUMN IF NOT EXISTS chatbot_conversions INTEGER DEFAULT 0,
ADD COLUMN IF NOT EXISTS whatsapp_sent INTEGER DEFAULT 0,
ADD COLUMN IF NOT EXISTS avg_recovery_score DECIMAL(5,2);

-- ============================================
-- FUNCTION: create_vip_alert
-- Creates a VIP alert and optionally updates case
-- ============================================
CREATE OR REPLACE FUNCTION public.create_vip_alert(
    p_case_id UUID,
    p_customer_id UUID,
    p_alert_type TEXT,
    p_cart_value DECIMAL DEFAULT NULL,
    p_cart_currency TEXT DEFAULT 'EUR',
    p_metadata JSONB DEFAULT '{}'
)
RETURNS UUID AS $$
DECLARE
    v_alert_id UUID;
BEGIN
    -- Insert alert
    INSERT INTO public.vip_alerts (
        case_id,
        customer_id,
        alert_type,
        cart_value,
        cart_currency,
        metadata
    )
    VALUES (
        p_case_id,
        p_customer_id,
        p_alert_type,
        p_cart_value,
        p_cart_currency,
        p_metadata
    )
    RETURNING id INTO v_alert_id;

    -- Update case VIP alert timestamp
    IF p_case_id IS NOT NULL THEN
        UPDATE public.recovery_cases
        SET
            is_vip_case = TRUE,
            vip_alerted_at = NOW()
        WHERE id = p_case_id;
    END IF;

    RETURN v_alert_id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: get_vip_cases_needing_attention
-- Returns VIP cases that haven't been contacted recently
-- ============================================
CREATE OR REPLACE FUNCTION public.get_vip_cases_needing_attention(
    p_hours_threshold INTEGER DEFAULT 12
)
RETURNS TABLE (
    case_id UUID,
    customer_id UUID,
    customer_email TEXT,
    customer_name TEXT,
    cart_value DECIMAL,
    cart_currency TEXT,
    current_step INTEGER,
    hours_since_contact DECIMAL,
    vip_reason TEXT
) AS $$
BEGIN
    RETURN QUERY
    SELECT
        rc.id as case_id,
        rc.customer_id,
        c.email as customer_email,
        COALESCE(c.full_name, c.first_name, 'VIP Customer') as customer_name,
        rc.cart_value,
        rc.cart_currency,
        rc.current_step,
        ROUND(EXTRACT(EPOCH FROM (NOW() - rc.last_contacted_at)) / 3600, 1) as hours_since_contact,
        rc.vip_reason
    FROM public.recovery_cases rc
    JOIN public.customers c ON c.id = rc.customer_id
    WHERE rc.is_vip_case = TRUE
      AND rc.status = 'active'
      AND (
          rc.last_contacted_at IS NULL
          OR rc.last_contacted_at < NOW() - (p_hours_threshold || ' hours')::INTERVAL
      )
    ORDER BY rc.cart_value DESC;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: get_digest_data
-- Returns all data needed for daily digest
-- ============================================
CREATE OR REPLACE FUNCTION public.get_digest_data(
    p_date DATE DEFAULT CURRENT_DATE - INTERVAL '1 day'
)
RETURNS JSONB AS $$
DECLARE
    v_daily_stats RECORD;
    v_weekly_stats RECORD;
    v_top_recoveries JSONB;
    v_vip_attention JSONB;
BEGIN
    -- Get daily stats
    SELECT * INTO v_daily_stats
    FROM public.daily_revenue_stats
    WHERE stat_date = p_date;

    -- Get weekly stats
    SELECT
        COUNT(*) as total_cases,
        SUM(CASE WHEN status = 'recovered' THEN 1 ELSE 0 END) as total_recovered,
        COALESCE(SUM(recovered_order_value), 0) as total_revenue,
        ROUND(AVG(recovery_score), 1) as avg_score,
        ROUND(
            (SUM(CASE WHEN status = 'recovered' THEN 1 ELSE 0 END)::DECIMAL / NULLIF(COUNT(*), 0)) * 100,
            1
        ) as recovery_rate
    INTO v_weekly_stats
    FROM public.recovery_cases
    WHERE created_at >= p_date - INTERVAL '6 days';

    -- Get top recoveries
    SELECT jsonb_agg(r ORDER BY r.amount DESC)
    INTO v_top_recoveries
    FROM (
        SELECT
            c.email as customer_email,
            COALESCE(c.full_name, c.first_name) as customer_name,
            rc.recovered_order_value as amount,
            rc.cart_currency as currency,
            rc.recovery_channel
        FROM public.recovery_cases rc
        JOIN public.customers c ON c.id = rc.customer_id
        WHERE rc.status = 'recovered'
          AND rc.recovered_at >= p_date
          AND rc.recovered_at < p_date + INTERVAL '1 day'
        ORDER BY rc.recovered_order_value DESC
        LIMIT 5
    ) r;

    -- Get VIP attention needed
    SELECT jsonb_agg(v)
    INTO v_vip_attention
    FROM (
        SELECT
            rc.id as case_id,
            c.email as customer_email,
            COALESCE(c.full_name, c.first_name) as customer_name,
            rc.cart_value,
            rc.cart_currency,
            ROUND(EXTRACT(EPOCH FROM (NOW() - rc.last_contacted_at)) / 3600, 1) as hours_since_contact
        FROM public.recovery_cases rc
        JOIN public.customers c ON c.id = rc.customer_id
        WHERE rc.is_vip_case = TRUE
          AND rc.status = 'active'
          AND rc.last_contacted_at < NOW() - INTERVAL '12 hours'
        ORDER BY rc.cart_value DESC
        LIMIT 5
    ) v;

    RETURN jsonb_build_object(
        'date', p_date,
        'daily', CASE WHEN v_daily_stats.id IS NOT NULL THEN row_to_json(v_daily_stats)::JSONB ELSE '{}'::JSONB END,
        'weekly', row_to_json(v_weekly_stats)::JSONB,
        'top_recoveries', COALESCE(v_top_recoveries, '[]'::JSONB),
        'vip_attention', COALESCE(v_vip_attention, '[]'::JSONB)
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: acknowledge_vip_alert
-- Marks an alert as acknowledged
-- ============================================
CREATE OR REPLACE FUNCTION public.acknowledge_vip_alert(
    p_alert_id UUID,
    p_acknowledged_by TEXT
)
RETURNS BOOLEAN AS $$
BEGIN
    UPDATE public.vip_alerts
    SET
        acknowledged_at = NOW(),
        acknowledged_by = p_acknowledged_by
    WHERE id = p_alert_id
      AND acknowledged_at IS NULL;

    RETURN FOUND;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: record_manual_followup
-- Records when team manually follows up on VIP case
-- ============================================
CREATE OR REPLACE FUNCTION public.record_manual_followup(
    p_case_id UUID,
    p_followed_up_by TEXT,
    p_notes TEXT DEFAULT NULL
)
RETURNS BOOLEAN AS $$
BEGIN
    UPDATE public.recovery_cases
    SET
        manual_followup_at = NOW(),
        manual_followup_by = p_followed_up_by,
        metadata = COALESCE(metadata, '{}'::JSONB) ||
            jsonb_build_object('manual_followup_notes', p_notes)
    WHERE id = p_case_id;

    RETURN FOUND;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- VIEW: VIP Dashboard Summary
-- ============================================
CREATE OR REPLACE VIEW public.v_vip_dashboard AS
SELECT
    COUNT(*) FILTER (WHERE rc.status = 'active') as active_vip_cases,
    COUNT(*) FILTER (WHERE rc.status = 'recovered') as recovered_vip_cases,
    COALESCE(SUM(rc.cart_value) FILTER (WHERE rc.status = 'active'), 0) as at_risk_value,
    COALESCE(SUM(rc.recovered_order_value) FILTER (WHERE rc.status = 'recovered'), 0) as recovered_value,
    COUNT(*) FILTER (
        WHERE rc.status = 'active'
        AND rc.last_contacted_at < NOW() - INTERVAL '12 hours'
    ) as needs_attention,
    ROUND(
        (COUNT(*) FILTER (WHERE rc.status = 'recovered')::DECIMAL /
         NULLIF(COUNT(*), 0)) * 100,
        1
    ) as vip_recovery_rate
FROM public.recovery_cases rc
WHERE rc.is_vip_case = TRUE
  AND rc.created_at >= CURRENT_DATE - INTERVAL '30 days';

GRANT SELECT ON public.v_vip_dashboard TO service_role, authenticated;

-- ============================================
-- VIEW: Channel Performance
-- ============================================
CREATE OR REPLACE VIEW public.v_channel_performance AS
SELECT
    t.channel,
    DATE(t.created_at) as date,
    COUNT(*) FILTER (WHERE t.action_type = 'sent') as sent,
    COUNT(*) FILTER (WHERE t.action_type = 'opened') as opened,
    COUNT(*) FILTER (WHERE t.action_type = 'clicked') as clicked,
    ROUND(
        (COUNT(*) FILTER (WHERE t.action_type = 'opened')::DECIMAL /
         NULLIF(COUNT(*) FILTER (WHERE t.action_type = 'sent'), 0)) * 100,
        2
    ) as open_rate,
    ROUND(
        (COUNT(*) FILTER (WHERE t.action_type = 'clicked')::DECIMAL /
         NULLIF(COUNT(*) FILTER (WHERE t.action_type = 'opened'), 0)) * 100,
        2
    ) as click_rate
FROM public.touchpoints t
WHERE t.created_at >= CURRENT_DATE - INTERVAL '30 days'
GROUP BY t.channel, DATE(t.created_at)
ORDER BY date DESC, channel;

GRANT SELECT ON public.v_channel_performance TO service_role, authenticated;

-- ============================================
-- VIEW: Recovery Performance by Sequence Type
-- ============================================
CREATE OR REPLACE VIEW public.v_sequence_performance AS
SELECT
    rc.sequence_type,
    COUNT(*) as total_cases,
    COUNT(*) FILTER (WHERE rc.status = 'recovered') as recovered,
    COUNT(*) FILTER (WHERE rc.status = 'expired') as expired,
    ROUND(AVG(rc.recovery_score), 1) as avg_score,
    ROUND(
        (COUNT(*) FILTER (WHERE rc.status = 'recovered')::DECIMAL /
         NULLIF(COUNT(*), 0)) * 100,
        1
    ) as recovery_rate,
    COALESCE(SUM(rc.recovered_order_value) FILTER (WHERE rc.status = 'recovered'), 0) as total_recovered,
    ROUND(AVG(rc.current_discount_percent) FILTER (WHERE rc.status = 'recovered'), 1) as avg_discount_used
FROM public.recovery_cases rc
WHERE rc.created_at >= CURRENT_DATE - INTERVAL '30 days'
GROUP BY rc.sequence_type
ORDER BY total_recovered DESC;

GRANT SELECT ON public.v_sequence_performance TO service_role, authenticated;

-- ============================================
-- RLS Policies for new tables
-- ============================================
ALTER TABLE public.vip_alerts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.monthly_revenue_stats ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Service role has full access to vip_alerts"
ON public.vip_alerts FOR ALL
TO service_role
USING (true)
WITH CHECK (true);

CREATE POLICY "Authenticated users can view vip_alerts"
ON public.vip_alerts FOR SELECT
TO authenticated
USING (true);

CREATE POLICY "Service role has full access to monthly_revenue_stats"
ON public.monthly_revenue_stats FOR ALL
TO service_role
USING (true)
WITH CHECK (true);

CREATE POLICY "Authenticated users can view monthly_revenue_stats"
ON public.monthly_revenue_stats FOR SELECT
TO authenticated
USING (true);

-- Success message
DO $$
BEGIN
    RAISE NOTICE 'Phase 4 VIP & Analytics migration completed successfully!';
END $$;
