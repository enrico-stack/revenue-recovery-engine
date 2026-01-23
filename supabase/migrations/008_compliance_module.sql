-- Revenue Recovery Engine - Phase 6: Compliance "Peace of Mind" Module
-- ==================================================================
-- Run this after 007_phase5_optimization.sql
-- Provides GDPR-compliant consent tracking and suppression management

-- ============================================
-- Consent Log Table
-- GDPR-compliant consent tracking with IP, timestamp, exact text shown
-- ============================================
CREATE TABLE IF NOT EXISTS public.consent_log (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    -- Customer identification
    customer_id UUID REFERENCES public.customers(id) ON DELETE CASCADE,
    email TEXT,
    phone TEXT,

    -- Consent details
    channel TEXT NOT NULL CHECK (channel IN ('email', 'sms', 'whatsapp', 'push', 'all')),
    consent_type TEXT NOT NULL CHECK (consent_type IN (
        'marketing',
        'transactional',
        'recovery',
        'newsletter',
        'sms_marketing',
        'whatsapp_marketing'
    )),
    consent_status TEXT NOT NULL CHECK (consent_status IN ('granted', 'revoked', 'pending')),

    -- Audit trail (GDPR requirement)
    consent_text TEXT NOT NULL, -- Exact text shown to customer at time of consent
    consent_version TEXT DEFAULT '1.0', -- Version of consent form
    consent_source TEXT NOT NULL CHECK (consent_source IN (
        'checkout',
        'account_creation',
        'popup',
        'footer_form',
        'preference_center',
        'import',
        'api',
        'manual'
    )),

    -- Legal proof
    ip_address INET,
    user_agent TEXT,
    page_url TEXT, -- Where consent was collected

    -- Timestamps
    consented_at TIMESTAMPTZ DEFAULT NOW(),
    expires_at TIMESTAMPTZ, -- Optional expiry (some jurisdictions require re-consent)
    revoked_at TIMESTAMPTZ,

    -- Metadata
    metadata JSONB DEFAULT '{}',
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Indexes for consent log
CREATE INDEX IF NOT EXISTS idx_consent_log_customer ON public.consent_log(customer_id);
CREATE INDEX IF NOT EXISTS idx_consent_log_email ON public.consent_log(email);
CREATE INDEX IF NOT EXISTS idx_consent_log_phone ON public.consent_log(phone);
CREATE INDEX IF NOT EXISTS idx_consent_log_channel ON public.consent_log(channel);
CREATE INDEX IF NOT EXISTS idx_consent_log_status ON public.consent_log(consent_status);
CREATE INDEX IF NOT EXISTS idx_consent_log_created ON public.consent_log(created_at DESC);

-- ============================================
-- Suppression List Table
-- Global suppression (bounces, complaints, STOP replies)
-- ============================================
CREATE TABLE IF NOT EXISTS public.suppression_list (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    -- Contact identification (at least one required)
    email TEXT,
    phone TEXT,
    customer_id UUID REFERENCES public.customers(id) ON DELETE SET NULL,

    -- Suppression details
    channel TEXT NOT NULL CHECK (channel IN ('email', 'sms', 'whatsapp', 'all')),
    suppression_type TEXT NOT NULL CHECK (suppression_type IN (
        'hard_bounce',
        'soft_bounce',
        'spam_complaint',
        'unsubscribe',
        'stop_reply',
        'invalid_number',
        'blocked',
        'manual',
        'gdpr_request',
        'legal_hold'
    )),

    -- Source tracking
    source TEXT NOT NULL CHECK (source IN (
        'resend_webhook',
        'twilio_webhook',
        'meta_webhook',
        'manual_entry',
        'api',
        'import',
        'gdpr_request'
    )),
    source_reference TEXT, -- External ID (e.g., Resend message ID, Twilio SID)

    -- Additional context
    reason TEXT, -- Human-readable reason
    error_code TEXT, -- Provider error code

    -- Suppression scope
    is_permanent BOOLEAN DEFAULT FALSE, -- Permanent vs temporary suppression
    expires_at TIMESTAMPTZ, -- For soft bounces, can retry after this date

    -- Metadata
    metadata JSONB DEFAULT '{}',
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW(),

    -- Ensure unique suppression per contact+channel
    CONSTRAINT suppression_contact_check CHECK (
        email IS NOT NULL OR phone IS NOT NULL OR customer_id IS NOT NULL
    )
);

-- Indexes for suppression list
CREATE INDEX IF NOT EXISTS idx_suppression_email ON public.suppression_list(email);
CREATE INDEX IF NOT EXISTS idx_suppression_phone ON public.suppression_list(phone);
CREATE INDEX IF NOT EXISTS idx_suppression_customer ON public.suppression_list(customer_id);
CREATE INDEX IF NOT EXISTS idx_suppression_channel ON public.suppression_list(channel);
CREATE INDEX IF NOT EXISTS idx_suppression_type ON public.suppression_list(suppression_type);
CREATE INDEX IF NOT EXISTS idx_suppression_permanent ON public.suppression_list(is_permanent) WHERE is_permanent = TRUE;
CREATE INDEX IF NOT EXISTS idx_suppression_created ON public.suppression_list(created_at DESC);

-- Unique constraint to prevent duplicate suppressions
CREATE UNIQUE INDEX IF NOT EXISTS idx_suppression_unique_email_channel
ON public.suppression_list(email, channel)
WHERE email IS NOT NULL AND is_permanent = TRUE;

CREATE UNIQUE INDEX IF NOT EXISTS idx_suppression_unique_phone_channel
ON public.suppression_list(phone, channel)
WHERE phone IS NOT NULL AND is_permanent = TRUE;

-- ============================================
-- GDPR Request Tracking Table
-- Track GDPR data requests (access, deletion, portability)
-- ============================================
CREATE TABLE IF NOT EXISTS public.gdpr_requests (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    -- Request details
    request_type TEXT NOT NULL CHECK (request_type IN (
        'access',        -- Right to access
        'deletion',      -- Right to be forgotten
        'portability',   -- Right to data portability
        'rectification', -- Right to correction
        'restriction',   -- Right to restrict processing
        'objection'      -- Right to object
    )),

    -- Requester identification
    customer_id UUID REFERENCES public.customers(id) ON DELETE SET NULL,
    email TEXT NOT NULL,

    -- Request tracking
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN (
        'pending',
        'in_progress',
        'completed',
        'rejected'
    )),

    -- Verification
    verified BOOLEAN DEFAULT FALSE,
    verification_method TEXT CHECK (verification_method IN (
        'email_confirmation',
        'phone_verification',
        'id_document',
        'existing_session'
    )),
    verified_at TIMESTAMPTZ,

    -- Processing
    assigned_to TEXT, -- Team member handling request
    notes TEXT,

    -- Compliance timing (GDPR: 30 days)
    requested_at TIMESTAMPTZ DEFAULT NOW(),
    due_date TIMESTAMPTZ DEFAULT (NOW() + INTERVAL '30 days'),
    completed_at TIMESTAMPTZ,

    -- Proof of completion
    completion_proof JSONB DEFAULT '{}', -- What was done, files sent, etc.

    metadata JSONB DEFAULT '{}',
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Indexes for GDPR requests
CREATE INDEX IF NOT EXISTS idx_gdpr_requests_email ON public.gdpr_requests(email);
CREATE INDEX IF NOT EXISTS idx_gdpr_requests_customer ON public.gdpr_requests(customer_id);
CREATE INDEX IF NOT EXISTS idx_gdpr_requests_status ON public.gdpr_requests(status);
CREATE INDEX IF NOT EXISTS idx_gdpr_requests_type ON public.gdpr_requests(request_type);
CREATE INDEX IF NOT EXISTS idx_gdpr_requests_due ON public.gdpr_requests(due_date) WHERE status IN ('pending', 'in_progress');

-- ============================================
-- Add compliance columns to daily stats
-- ============================================
ALTER TABLE public.daily_revenue_stats
ADD COLUMN IF NOT EXISTS consent_grants INTEGER DEFAULT 0,
ADD COLUMN IF NOT EXISTS consent_revokes INTEGER DEFAULT 0,
ADD COLUMN IF NOT EXISTS suppressions_added INTEGER DEFAULT 0,
ADD COLUMN IF NOT EXISTS gdpr_requests INTEGER DEFAULT 0,
ADD COLUMN IF NOT EXISTS blocked_by_compliance INTEGER DEFAULT 0;

-- ============================================
-- FUNCTION: Check Contact Compliance
-- Returns can_contact + reason for any channel
-- ============================================
CREATE OR REPLACE FUNCTION public.check_contact_compliance(
    p_customer_id UUID,
    p_channel TEXT,
    p_email TEXT DEFAULT NULL,
    p_phone TEXT DEFAULT NULL
)
RETURNS JSONB AS $$
DECLARE
    v_suppressed RECORD;
    v_consent RECORD;
    v_can_contact BOOLEAN := TRUE;
    v_reasons TEXT[] := ARRAY[]::TEXT[];
    v_consent_required BOOLEAN := TRUE;
BEGIN
    -- 1. Check suppression list (highest priority)
    -- Check by email
    IF p_email IS NOT NULL THEN
        SELECT * INTO v_suppressed
        FROM public.suppression_list
        WHERE email = p_email
          AND (channel = p_channel OR channel = 'all')
          AND (is_permanent = TRUE OR expires_at > NOW() OR expires_at IS NULL)
        LIMIT 1;

        IF FOUND THEN
            v_can_contact := FALSE;
            v_reasons := array_append(v_reasons,
                'suppressed:' || v_suppressed.suppression_type || ':email');
        END IF;
    END IF;

    -- Check by phone
    IF p_phone IS NOT NULL AND v_can_contact THEN
        SELECT * INTO v_suppressed
        FROM public.suppression_list
        WHERE phone = p_phone
          AND (channel = p_channel OR channel = 'all')
          AND (is_permanent = TRUE OR expires_at > NOW() OR expires_at IS NULL)
        LIMIT 1;

        IF FOUND THEN
            v_can_contact := FALSE;
            v_reasons := array_append(v_reasons,
                'suppressed:' || v_suppressed.suppression_type || ':phone');
        END IF;
    END IF;

    -- Check by customer_id
    IF p_customer_id IS NOT NULL AND v_can_contact THEN
        SELECT * INTO v_suppressed
        FROM public.suppression_list
        WHERE customer_id = p_customer_id
          AND (channel = p_channel OR channel = 'all')
          AND (is_permanent = TRUE OR expires_at > NOW() OR expires_at IS NULL)
        LIMIT 1;

        IF FOUND THEN
            v_can_contact := FALSE;
            v_reasons := array_append(v_reasons,
                'suppressed:' || v_suppressed.suppression_type || ':customer');
        END IF;
    END IF;

    -- 2. Check consent (if not already blocked by suppression)
    IF v_can_contact THEN
        -- Look for active consent for this channel
        SELECT * INTO v_consent
        FROM public.consent_log
        WHERE (
            (p_customer_id IS NOT NULL AND customer_id = p_customer_id) OR
            (p_email IS NOT NULL AND email = p_email) OR
            (p_phone IS NOT NULL AND phone = p_phone)
        )
        AND (channel = p_channel OR channel = 'all')
        AND consent_type IN ('marketing', 'recovery')
        AND consent_status = 'granted'
        AND (expires_at IS NULL OR expires_at > NOW())
        ORDER BY consented_at DESC
        LIMIT 1;

        IF NOT FOUND THEN
            -- Check if we have any consent record at all
            SELECT * INTO v_consent
            FROM public.consent_log
            WHERE (
                (p_customer_id IS NOT NULL AND customer_id = p_customer_id) OR
                (p_email IS NOT NULL AND email = p_email) OR
                (p_phone IS NOT NULL AND phone = p_phone)
            )
            AND (channel = p_channel OR channel = 'all')
            ORDER BY created_at DESC
            LIMIT 1;

            IF FOUND AND v_consent.consent_status = 'revoked' THEN
                v_can_contact := FALSE;
                v_reasons := array_append(v_reasons, 'consent_revoked');
            ELSE
                -- No consent record - check channel requirements
                -- Email marketing usually requires opt-in
                -- SMS/WhatsApp always require explicit consent
                IF p_channel IN ('sms', 'whatsapp') THEN
                    v_can_contact := FALSE;
                    v_reasons := array_append(v_reasons, 'no_consent_' || p_channel);
                ELSE
                    -- Email - depends on jurisdiction and context
                    -- For recovery emails (transactional), may not require consent
                    v_reasons := array_append(v_reasons, 'implicit_consent');
                END IF;
            END IF;
        END IF;
    END IF;

    -- 3. Return result
    RETURN jsonb_build_object(
        'can_contact', v_can_contact,
        'channel', p_channel,
        'reasons', v_reasons,
        'checked_at', NOW(),
        'consent_on_file', v_consent IS NOT NULL,
        'suppression_found', v_suppressed IS NOT NULL
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: Record Consent
-- Logs consent with full audit trail
-- ============================================
CREATE OR REPLACE FUNCTION public.record_consent(
    p_customer_id UUID DEFAULT NULL,
    p_email TEXT DEFAULT NULL,
    p_phone TEXT DEFAULT NULL,
    p_channel TEXT DEFAULT 'all',
    p_consent_type TEXT DEFAULT 'marketing',
    p_consent_status TEXT DEFAULT 'granted',
    p_consent_text TEXT DEFAULT 'I agree to receive marketing communications',
    p_consent_version TEXT DEFAULT '1.0',
    p_consent_source TEXT DEFAULT 'api',
    p_ip_address INET DEFAULT NULL,
    p_user_agent TEXT DEFAULT NULL,
    p_page_url TEXT DEFAULT NULL
)
RETURNS UUID AS $$
DECLARE
    v_consent_id UUID;
BEGIN
    INSERT INTO public.consent_log (
        customer_id,
        email,
        phone,
        channel,
        consent_type,
        consent_status,
        consent_text,
        consent_version,
        consent_source,
        ip_address,
        user_agent,
        page_url,
        consented_at,
        revoked_at
    )
    VALUES (
        p_customer_id,
        p_email,
        p_phone,
        p_channel,
        p_consent_type,
        p_consent_status,
        p_consent_text,
        p_consent_version,
        p_consent_source,
        p_ip_address,
        p_user_agent,
        p_page_url,
        CASE WHEN p_consent_status = 'granted' THEN NOW() ELSE NULL END,
        CASE WHEN p_consent_status = 'revoked' THEN NOW() ELSE NULL END
    )
    RETURNING id INTO v_consent_id;

    RETURN v_consent_id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: Add to Suppression List
-- Adds contact to suppression with deduplication
-- ============================================
CREATE OR REPLACE FUNCTION public.add_to_suppression(
    p_email TEXT DEFAULT NULL,
    p_phone TEXT DEFAULT NULL,
    p_customer_id UUID DEFAULT NULL,
    p_channel TEXT DEFAULT 'all',
    p_suppression_type TEXT DEFAULT 'manual',
    p_source TEXT DEFAULT 'api',
    p_source_reference TEXT DEFAULT NULL,
    p_reason TEXT DEFAULT NULL,
    p_error_code TEXT DEFAULT NULL,
    p_is_permanent BOOLEAN DEFAULT FALSE,
    p_expires_at TIMESTAMPTZ DEFAULT NULL
)
RETURNS UUID AS $$
DECLARE
    v_suppression_id UUID;
BEGIN
    -- Use upsert to handle duplicates
    INSERT INTO public.suppression_list (
        email,
        phone,
        customer_id,
        channel,
        suppression_type,
        source,
        source_reference,
        reason,
        error_code,
        is_permanent,
        expires_at
    )
    VALUES (
        p_email,
        p_phone,
        p_customer_id,
        p_channel,
        p_suppression_type,
        p_source,
        p_source_reference,
        p_reason,
        p_error_code,
        p_is_permanent,
        p_expires_at
    )
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_suppression_id;

    -- If no insert (duplicate), get existing ID
    IF v_suppression_id IS NULL THEN
        SELECT id INTO v_suppression_id
        FROM public.suppression_list
        WHERE (email = p_email OR (email IS NULL AND p_email IS NULL))
          AND (phone = p_phone OR (phone IS NULL AND p_phone IS NULL))
          AND channel = p_channel
          AND is_permanent = TRUE
        LIMIT 1;
    END IF;

    RETURN v_suppression_id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- FUNCTION: Process STOP Reply
-- Handles STOP/UNSUBSCRIBE replies from SMS/WhatsApp
-- ============================================
CREATE OR REPLACE FUNCTION public.process_stop_reply(
    p_phone TEXT,
    p_channel TEXT,
    p_message_text TEXT DEFAULT NULL
)
RETURNS JSONB AS $$
DECLARE
    v_customer_id UUID;
    v_suppression_id UUID;
    v_consent_id UUID;
BEGIN
    -- Find customer by phone
    SELECT id INTO v_customer_id
    FROM public.customers
    WHERE phone = p_phone
    LIMIT 1;

    -- Add to suppression list
    v_suppression_id := public.add_to_suppression(
        p_phone := p_phone,
        p_customer_id := v_customer_id,
        p_channel := p_channel,
        p_suppression_type := 'stop_reply',
        p_source := CASE p_channel
            WHEN 'sms' THEN 'twilio_webhook'
            WHEN 'whatsapp' THEN 'meta_webhook'
            ELSE 'api'
        END,
        p_reason := COALESCE(p_message_text, 'STOP received'),
        p_is_permanent := TRUE
    );

    -- Record consent revocation
    v_consent_id := public.record_consent(
        p_customer_id := v_customer_id,
        p_phone := p_phone,
        p_channel := p_channel,
        p_consent_type := 'marketing',
        p_consent_status := 'revoked',
        p_consent_text := 'Opted out via ' || UPPER(p_channel) || ' STOP reply',
        p_consent_source := 'api'
    );

    RETURN jsonb_build_object(
        'success', TRUE,
        'phone', p_phone,
        'channel', p_channel,
        'suppression_id', v_suppression_id,
        'consent_id', v_consent_id,
        'customer_id', v_customer_id
    );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- ============================================
-- VIEW: Compliance Dashboard Summary
-- ============================================
CREATE OR REPLACE VIEW public.v_compliance_summary AS
WITH consent_stats AS (
    SELECT
        channel,
        consent_status,
        COUNT(*) as count
    FROM public.consent_log
    WHERE created_at >= CURRENT_DATE - INTERVAL '30 days'
    GROUP BY channel, consent_status
),
suppression_stats AS (
    SELECT
        channel,
        suppression_type,
        COUNT(*) as count
    FROM public.suppression_list
    WHERE created_at >= CURRENT_DATE - INTERVAL '30 days'
    GROUP BY channel, suppression_type
),
gdpr_stats AS (
    SELECT
        request_type,
        status,
        COUNT(*) as count
    FROM public.gdpr_requests
    WHERE created_at >= CURRENT_DATE - INTERVAL '30 days'
    GROUP BY request_type, status
)
SELECT
    'consent' as category,
    jsonb_agg(jsonb_build_object(
        'channel', channel,
        'status', consent_status,
        'count', count
    )) as data
FROM consent_stats
UNION ALL
SELECT
    'suppressions' as category,
    jsonb_agg(jsonb_build_object(
        'channel', channel,
        'type', suppression_type,
        'count', count
    )) as data
FROM suppression_stats
UNION ALL
SELECT
    'gdpr_requests' as category,
    jsonb_agg(jsonb_build_object(
        'type', request_type,
        'status', status,
        'count', count
    )) as data
FROM gdpr_stats;

GRANT SELECT ON public.v_compliance_summary TO service_role, authenticated;

-- ============================================
-- VIEW: Consent Status by Channel
-- ============================================
CREATE OR REPLACE VIEW public.v_consent_by_channel AS
SELECT
    channel,
    COUNT(*) FILTER (WHERE consent_status = 'granted' AND (expires_at IS NULL OR expires_at > NOW())) as opted_in,
    COUNT(*) FILTER (WHERE consent_status = 'revoked') as opted_out,
    COUNT(*) FILTER (WHERE consent_status = 'pending') as pending,
    ROUND(
        COUNT(*) FILTER (WHERE consent_status = 'granted' AND (expires_at IS NULL OR expires_at > NOW()))::DECIMAL /
        NULLIF(COUNT(*), 0) * 100, 2
    ) as opt_in_rate
FROM public.consent_log
GROUP BY channel
ORDER BY channel;

GRANT SELECT ON public.v_consent_by_channel TO service_role, authenticated;

-- ============================================
-- VIEW: Suppression Stats
-- ============================================
CREATE OR REPLACE VIEW public.v_suppression_stats AS
SELECT
    channel,
    suppression_type,
    source,
    COUNT(*) as total,
    COUNT(*) FILTER (WHERE is_permanent) as permanent,
    COUNT(*) FILTER (WHERE NOT is_permanent AND (expires_at IS NULL OR expires_at > NOW())) as temporary,
    COUNT(*) FILTER (WHERE created_at >= CURRENT_DATE - INTERVAL '7 days') as last_7_days,
    COUNT(*) FILTER (WHERE created_at >= CURRENT_DATE - INTERVAL '30 days') as last_30_days
FROM public.suppression_list
GROUP BY channel, suppression_type, source
ORDER BY total DESC;

GRANT SELECT ON public.v_suppression_stats TO service_role, authenticated;

-- ============================================
-- VIEW: Pending GDPR Requests
-- ============================================
CREATE OR REPLACE VIEW public.v_gdpr_pending AS
SELECT
    id,
    request_type,
    email,
    status,
    verified,
    requested_at,
    due_date,
    (due_date - NOW()) as time_remaining,
    CASE
        WHEN due_date < NOW() THEN 'overdue'
        WHEN due_date < NOW() + INTERVAL '7 days' THEN 'urgent'
        ELSE 'on_track'
    END as urgency,
    assigned_to,
    notes
FROM public.gdpr_requests
WHERE status IN ('pending', 'in_progress')
ORDER BY due_date ASC;

GRANT SELECT ON public.v_gdpr_pending TO service_role, authenticated;

-- ============================================
-- RLS Policies for new tables
-- ============================================
ALTER TABLE public.consent_log ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.suppression_list ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.gdpr_requests ENABLE ROW LEVEL SECURITY;

-- Consent log policies
CREATE POLICY "Service role has full access to consent_log"
ON public.consent_log FOR ALL
TO service_role
USING (true)
WITH CHECK (true);

CREATE POLICY "Authenticated users can view consent_log"
ON public.consent_log FOR SELECT
TO authenticated
USING (true);

-- Suppression list policies
CREATE POLICY "Service role has full access to suppression_list"
ON public.suppression_list FOR ALL
TO service_role
USING (true)
WITH CHECK (true);

CREATE POLICY "Authenticated users can view suppression_list"
ON public.suppression_list FOR SELECT
TO authenticated
USING (true);

-- GDPR requests policies
CREATE POLICY "Service role has full access to gdpr_requests"
ON public.gdpr_requests FOR ALL
TO service_role
USING (true)
WITH CHECK (true);

CREATE POLICY "Authenticated users can view gdpr_requests"
ON public.gdpr_requests FOR SELECT
TO authenticated
USING (true);

-- ============================================
-- Triggers for updated_at
-- ============================================
CREATE TRIGGER update_consent_log_updated_at
    BEFORE UPDATE ON public.consent_log
    FOR EACH ROW
    EXECUTE FUNCTION public.update_updated_at_column();

CREATE TRIGGER update_suppression_list_updated_at
    BEFORE UPDATE ON public.suppression_list
    FOR EACH ROW
    EXECUTE FUNCTION public.update_updated_at_column();

CREATE TRIGGER update_gdpr_requests_updated_at
    BEFORE UPDATE ON public.gdpr_requests
    FOR EACH ROW
    EXECUTE FUNCTION public.update_updated_at_column();

-- Success message
DO $$
BEGIN
    RAISE NOTICE 'Phase 6 Compliance Module migration completed successfully!';
    RAISE NOTICE 'Tables created: consent_log, suppression_list, gdpr_requests';
    RAISE NOTICE 'Functions created: check_contact_compliance, record_consent, add_to_suppression, process_stop_reply';
    RAISE NOTICE 'Views created: v_compliance_summary, v_consent_by_channel, v_suppression_stats, v_gdpr_pending';
END $$;
