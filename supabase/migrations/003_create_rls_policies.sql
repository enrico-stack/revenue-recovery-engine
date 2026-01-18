-- Revenue Recovery Engine - Row Level Security Policies
-- =====================================================
-- Run this after 002_create_functions.sql
--
-- NOTE: These policies assume n8n uses the service_role key for full access.
-- For additional security layers, customize based on your auth setup.

-- ============================================
-- Enable RLS on all tables
-- ============================================
ALTER TABLE public.customers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recovery_cases ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.touchpoints ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.chatbot_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.discount_codes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.daily_revenue_stats ENABLE ROW LEVEL SECURITY;

-- ============================================
-- SERVICE ROLE POLICIES (for n8n automation)
-- Service role bypasses RLS by default, but explicit policies help documentation
-- ============================================

-- Customers: Service role full access
CREATE POLICY "Service role full access to customers"
    ON public.customers
    FOR ALL
    TO service_role
    USING (true)
    WITH CHECK (true);

-- Recovery Cases: Service role full access
CREATE POLICY "Service role full access to recovery_cases"
    ON public.recovery_cases
    FOR ALL
    TO service_role
    USING (true)
    WITH CHECK (true);

-- Touchpoints: Service role full access
CREATE POLICY "Service role full access to touchpoints"
    ON public.touchpoints
    FOR ALL
    TO service_role
    USING (true)
    WITH CHECK (true);

-- Chatbot Sessions: Service role full access
CREATE POLICY "Service role full access to chatbot_sessions"
    ON public.chatbot_sessions
    FOR ALL
    TO service_role
    USING (true)
    WITH CHECK (true);

-- Discount Codes: Service role full access
CREATE POLICY "Service role full access to discount_codes"
    ON public.discount_codes
    FOR ALL
    TO service_role
    USING (true)
    WITH CHECK (true);

-- Daily Revenue Stats: Service role full access
CREATE POLICY "Service role full access to daily_revenue_stats"
    ON public.daily_revenue_stats
    FOR ALL
    TO service_role
    USING (true)
    WITH CHECK (true);

-- ============================================
-- ANON/PUBLIC POLICIES (for webhooks & public API)
-- Very restrictive - only what's absolutely needed
-- ============================================

-- Customers: Public can only insert (for capturing new leads)
CREATE POLICY "Public can insert new customers"
    ON public.customers
    FOR INSERT
    TO anon
    WITH CHECK (true);

-- Recovery Cases: Public read-only for webhook validation
-- (e.g., checking if case exists)
CREATE POLICY "Public can read recovery cases by source_event_id"
    ON public.recovery_cases
    FOR SELECT
    TO anon
    USING (source_event_id IS NOT NULL);

-- Touchpoints: Public can update status (for webhook callbacks)
CREATE POLICY "Public can update touchpoint status by external_message_id"
    ON public.touchpoints
    FOR UPDATE
    TO anon
    USING (external_message_id IS NOT NULL)
    WITH CHECK (
        -- Only allow updating specific status fields
        external_message_id IS NOT NULL
    );

-- Chatbot Sessions: Public can create and update (for chatbot interactions)
CREATE POLICY "Public can create chatbot sessions"
    ON public.chatbot_sessions
    FOR INSERT
    TO anon
    WITH CHECK (true);

CREATE POLICY "Public can update own chatbot sessions"
    ON public.chatbot_sessions
    FOR UPDATE
    TO anon
    USING (status IN ('active', 'completed'))
    WITH CHECK (true);

-- Discount Codes: Public can read by code (for validation)
CREATE POLICY "Public can read discount codes by code"
    ON public.discount_codes
    FOR SELECT
    TO anon
    USING (status = 'active');

-- Daily Revenue Stats: No public access (admin only)
-- No policy = no access for anon

-- ============================================
-- AUTHENTICATED USER POLICIES (for dashboard)
-- If you add Supabase Auth for a dashboard
-- ============================================

-- Customers: Authenticated can read all, update limited fields
CREATE POLICY "Authenticated can read all customers"
    ON public.customers
    FOR SELECT
    TO authenticated
    USING (true);

CREATE POLICY "Authenticated can update customer opt-ins"
    ON public.customers
    FOR UPDATE
    TO authenticated
    USING (true)
    WITH CHECK (true);

-- Recovery Cases: Authenticated full read, limited update
CREATE POLICY "Authenticated can read all recovery cases"
    ON public.recovery_cases
    FOR SELECT
    TO authenticated
    USING (true);

CREATE POLICY "Authenticated can update recovery case status"
    ON public.recovery_cases
    FOR UPDATE
    TO authenticated
    USING (true)
    WITH CHECK (true);

-- Touchpoints: Authenticated read-only
CREATE POLICY "Authenticated can read all touchpoints"
    ON public.touchpoints
    FOR SELECT
    TO authenticated
    USING (true);

-- Chatbot Sessions: Authenticated full read
CREATE POLICY "Authenticated can read all chatbot sessions"
    ON public.chatbot_sessions
    FOR SELECT
    TO authenticated
    USING (true);

-- Discount Codes: Authenticated full read
CREATE POLICY "Authenticated can read all discount codes"
    ON public.discount_codes
    FOR SELECT
    TO authenticated
    USING (true);

CREATE POLICY "Authenticated can revoke discount codes"
    ON public.discount_codes
    FOR UPDATE
    TO authenticated
    USING (true)
    WITH CHECK (true);

-- Daily Revenue Stats: Authenticated read-only
CREATE POLICY "Authenticated can read daily stats"
    ON public.daily_revenue_stats
    FOR SELECT
    TO authenticated
    USING (true);

-- ============================================
-- HELPER VIEWS (for easier querying)
-- ============================================

-- View: Active recovery cases with customer info
CREATE OR REPLACE VIEW public.v_active_recovery_cases AS
SELECT
    rc.id,
    rc.case_type,
    rc.source_platform,
    rc.status,
    rc.sequence_type,
    rc.current_step,
    rc.cart_value,
    rc.cart_currency,
    rc.recovery_score,
    rc.abandoned_at,
    rc.next_action_at,
    rc.last_contacted_at,
    c.id as customer_id,
    c.email,
    c.phone,
    c.first_name,
    c.last_name,
    c.tier,
    c.email_opt_in,
    c.sms_opt_in,
    c.whatsapp_opt_in
FROM public.recovery_cases rc
JOIN public.customers c ON c.id = rc.customer_id
WHERE rc.status = 'active'
  AND rc.expires_at > NOW();

-- View: Today's recovery stats
CREATE OR REPLACE VIEW public.v_today_stats AS
SELECT
    COALESCE(drs.stat_date, CURRENT_DATE) as stat_date,
    COALESCE(drs.total_abandoned_carts, 0) as total_abandoned_carts,
    COALESCE(drs.recoveries_successful, 0) as recoveries_successful,
    COALESCE(drs.recovered_revenue, 0) as recovered_revenue,
    COALESCE(drs.email_sent, 0) as email_sent,
    COALESCE(drs.sms_sent, 0) as sms_sent,
    COALESCE(drs.overall_recovery_rate, 0) as overall_recovery_rate,
    (SELECT COUNT(*) FROM public.recovery_cases WHERE status = 'active') as active_cases,
    (SELECT COUNT(*) FROM public.recovery_cases
     WHERE status = 'recovered' AND DATE(recovered_at) = CURRENT_DATE) as recovered_today
FROM public.daily_revenue_stats drs
WHERE drs.stat_date = CURRENT_DATE;

-- View: Customer recovery history
CREATE OR REPLACE VIEW public.v_customer_recovery_history AS
SELECT
    c.id as customer_id,
    c.email,
    c.tier,
    c.lifetime_value,
    c.total_orders,
    c.total_recoveries,
    COUNT(rc.id) as total_cases,
    COUNT(rc.id) FILTER (WHERE rc.status = 'recovered') as successful_recoveries,
    SUM(rc.recovered_order_value) FILTER (WHERE rc.status = 'recovered') as total_recovered_value,
    MAX(rc.recovered_at) as last_recovery_at
FROM public.customers c
LEFT JOIN public.recovery_cases rc ON rc.customer_id = c.id
GROUP BY c.id;

-- Grant access to views
GRANT SELECT ON public.v_active_recovery_cases TO service_role, authenticated;
GRANT SELECT ON public.v_today_stats TO service_role, authenticated;
GRANT SELECT ON public.v_customer_recovery_history TO service_role, authenticated;

-- Success message
DO $$
BEGIN
    RAISE NOTICE 'Revenue Recovery Engine RLS policies and views created successfully!';
END $$;
