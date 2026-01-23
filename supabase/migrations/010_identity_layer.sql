-- =====================================================
-- Migration: 010_identity_layer.sql
-- Purpose: Identity matching for +20-30% improved match rate
-- Phase: 2 - Identity Layer (Market Review Implementation)
-- =====================================================

-- Table: soft_identities
-- Stores probabilistic identity signals for matching visitors to customers
CREATE TABLE IF NOT EXISTS soft_identities (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    merchant_id UUID NOT NULL REFERENCES merchants(id) ON DELETE CASCADE,

    -- Identity signals (at least one required)
    rre_cookie_id TEXT,                          -- First-party cookie identifier (365 days)
    partial_email TEXT,                          -- First chars of email (before @, hashed)
    email_domain TEXT,                           -- Domain part of email
    full_email_hash TEXT,                        -- SHA-256 hash of full email
    phone_last4 TEXT,                            -- Last 4 digits of phone
    url_contact_id TEXT,                         -- k_id, contact_id, etc from URL params
    utm_email TEXT,                              -- utm_email parameter value
    browser_fingerprint TEXT,                    -- Canvas/WebGL fingerprint hash

    -- Customer matching
    customer_id UUID REFERENCES customers(id),   -- Matched customer (NULL = unmatched)
    match_confidence DECIMAL(5,2),               -- 0-100% confidence score
    match_method TEXT,                           -- How the match was made
    matched_at TIMESTAMPTZ,                      -- When the match occurred

    -- Context
    first_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    page_views INTEGER NOT NULL DEFAULT 1,
    cart_views INTEGER NOT NULL DEFAULT 0,

    -- Metadata
    user_agent TEXT,
    ip_address INET,
    referrer TEXT,
    landing_page TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    -- Constraints
    CONSTRAINT at_least_one_signal CHECK (
        rre_cookie_id IS NOT NULL OR
        partial_email IS NOT NULL OR
        full_email_hash IS NOT NULL OR
        phone_last4 IS NOT NULL OR
        url_contact_id IS NOT NULL OR
        utm_email IS NOT NULL OR
        browser_fingerprint IS NOT NULL
    )
);

-- Indexes for fast lookups
CREATE INDEX IF NOT EXISTS idx_soft_identities_merchant ON soft_identities(merchant_id);
CREATE INDEX IF NOT EXISTS idx_soft_identities_cookie ON soft_identities(rre_cookie_id) WHERE rre_cookie_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_soft_identities_email_hash ON soft_identities(full_email_hash) WHERE full_email_hash IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_soft_identities_url_contact ON soft_identities(url_contact_id) WHERE url_contact_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_soft_identities_customer ON soft_identities(customer_id) WHERE customer_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_soft_identities_unmatched ON soft_identities(merchant_id, created_at) WHERE customer_id IS NULL;


-- Table: identity_signals
-- Individual capture events for auditing and debugging
CREATE TABLE IF NOT EXISTS identity_signals (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    soft_identity_id UUID REFERENCES soft_identities(id) ON DELETE CASCADE,
    merchant_id UUID NOT NULL REFERENCES merchants(id) ON DELETE CASCADE,

    -- Signal details
    signal_type TEXT NOT NULL CHECK (signal_type IN (
        'cookie_set',        -- New RRE cookie created
        'cookie_read',       -- Existing cookie found
        'email_keystroke',   -- Email captured from form input
        'email_form_submit', -- Email from form submission
        'url_param',         -- Identity from URL parameter
        'email_click',       -- Click from email link with rre_id
        'cross_device'       -- Cross-device match attempt
    )),
    signal_value TEXT NOT NULL,              -- The actual signal value captured

    -- Context
    page_url TEXT NOT NULL,
    page_title TEXT,
    timestamp TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    -- Session info
    session_id TEXT,
    ip_address INET,
    user_agent TEXT,

    -- Result
    matched_to_customer BOOLEAN DEFAULT FALSE,
    customer_id UUID REFERENCES customers(id),

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Indexes
CREATE INDEX IF NOT EXISTS idx_identity_signals_soft_identity ON identity_signals(soft_identity_id);
CREATE INDEX IF NOT EXISTS idx_identity_signals_merchant ON identity_signals(merchant_id);
CREATE INDEX IF NOT EXISTS idx_identity_signals_type ON identity_signals(signal_type);
CREATE INDEX IF NOT EXISTS idx_identity_signals_timestamp ON identity_signals(timestamp DESC);


-- Table: email_link_tracking
-- Tracks RRE IDs appended to email links
CREATE TABLE IF NOT EXISTS email_link_tracking (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    merchant_id UUID NOT NULL REFERENCES merchants(id) ON DELETE CASCADE,
    customer_id UUID NOT NULL REFERENCES customers(id) ON DELETE CASCADE,
    case_id UUID REFERENCES recovery_cases(id),

    -- Tracking info
    rre_link_id TEXT NOT NULL UNIQUE,            -- Unique ID for this link
    original_url TEXT NOT NULL,                   -- The original link URL
    tracked_url TEXT NOT NULL,                    -- URL with ?rre_id= appended

    -- Email context
    email_template TEXT,
    email_sent_at TIMESTAMPTZ,
    touchpoint_number INTEGER,

    -- Click tracking
    clicked BOOLEAN DEFAULT FALSE,
    clicked_at TIMESTAMPTZ,
    click_ip INET,
    click_user_agent TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Indexes
CREATE INDEX IF NOT EXISTS idx_email_link_tracking_merchant ON email_link_tracking(merchant_id);
CREATE INDEX IF NOT EXISTS idx_email_link_tracking_link_id ON email_link_tracking(rre_link_id);
CREATE INDEX IF NOT EXISTS idx_email_link_tracking_customer ON email_link_tracking(customer_id);


-- Function: match_soft_identity_to_customer
-- Attempts to match a soft identity to a known customer
CREATE OR REPLACE FUNCTION match_soft_identity_to_customer(
    p_soft_identity_id UUID
) RETURNS JSON AS $$
DECLARE
    v_identity RECORD;
    v_customer RECORD;
    v_match_found BOOLEAN := FALSE;
    v_match_method TEXT;
    v_confidence DECIMAL(5,2);
BEGIN
    -- Get the soft identity
    SELECT * INTO v_identity FROM soft_identities WHERE id = p_soft_identity_id;

    IF v_identity IS NULL THEN
        RETURN json_build_object('matched', FALSE, 'reason', 'identity_not_found');
    END IF;

    -- Already matched?
    IF v_identity.customer_id IS NOT NULL THEN
        RETURN json_build_object('matched', TRUE, 'customer_id', v_identity.customer_id, 'method', 'already_matched');
    END IF;

    -- Try matching by full email hash (highest confidence)
    IF v_identity.full_email_hash IS NOT NULL THEN
        SELECT * INTO v_customer
        FROM customers
        WHERE merchant_id = v_identity.merchant_id
          AND encode(sha256(lower(email)::bytea), 'hex') = v_identity.full_email_hash
        LIMIT 1;

        IF FOUND THEN
            v_match_found := TRUE;
            v_match_method := 'email_hash';
            v_confidence := 99.0;
        END IF;
    END IF;

    -- Try matching by URL contact ID (very high confidence)
    IF NOT v_match_found AND v_identity.url_contact_id IS NOT NULL THEN
        -- Check email_link_tracking for rre_id matches
        SELECT c.* INTO v_customer
        FROM email_link_tracking elt
        JOIN customers c ON c.id = elt.customer_id
        WHERE elt.rre_link_id = v_identity.url_contact_id
          AND c.merchant_id = v_identity.merchant_id
        LIMIT 1;

        IF FOUND THEN
            v_match_found := TRUE;
            v_match_method := 'email_link_click';
            v_confidence := 98.0;
        END IF;
    END IF;

    -- Try matching by utm_email (high confidence)
    IF NOT v_match_found AND v_identity.utm_email IS NOT NULL THEN
        SELECT * INTO v_customer
        FROM customers
        WHERE merchant_id = v_identity.merchant_id
          AND lower(email) = lower(v_identity.utm_email)
        LIMIT 1;

        IF FOUND THEN
            v_match_found := TRUE;
            v_match_method := 'utm_email';
            v_confidence := 95.0;
        END IF;
    END IF;

    -- Try matching by partial email + domain (medium-high confidence)
    IF NOT v_match_found AND v_identity.partial_email IS NOT NULL AND v_identity.email_domain IS NOT NULL THEN
        SELECT * INTO v_customer
        FROM customers
        WHERE merchant_id = v_identity.merchant_id
          AND split_part(lower(email), '@', 2) = v_identity.email_domain
          AND left(split_part(lower(email), '@', 1), length(v_identity.partial_email)) = v_identity.partial_email
        LIMIT 1;

        IF FOUND THEN
            v_match_found := TRUE;
            v_match_method := 'partial_email';
            v_confidence := 85.0;
        END IF;
    END IF;

    -- Try matching by phone last 4 (medium confidence - may have multiple matches)
    IF NOT v_match_found AND v_identity.phone_last4 IS NOT NULL THEN
        SELECT * INTO v_customer
        FROM customers
        WHERE merchant_id = v_identity.merchant_id
          AND phone IS NOT NULL
          AND right(regexp_replace(phone, '[^0-9]', '', 'g'), 4) = v_identity.phone_last4
        LIMIT 1;

        IF FOUND THEN
            v_match_found := TRUE;
            v_match_method := 'phone_last4';
            v_confidence := 70.0;
        END IF;
    END IF;

    -- Try matching by cookie history (check if cookie has been used by a known customer)
    IF NOT v_match_found AND v_identity.rre_cookie_id IS NOT NULL THEN
        -- Look for other soft identities with same cookie that have been matched
        SELECT customer_id INTO v_customer
        FROM soft_identities
        WHERE merchant_id = v_identity.merchant_id
          AND rre_cookie_id = v_identity.rre_cookie_id
          AND customer_id IS NOT NULL
          AND id != v_identity.id
        ORDER BY matched_at DESC
        LIMIT 1;

        IF v_customer.customer_id IS NOT NULL THEN
            SELECT * INTO v_customer FROM customers WHERE id = v_customer.customer_id;
            v_match_found := TRUE;
            v_match_method := 'cookie_history';
            v_confidence := 80.0;
        END IF;
    END IF;

    -- Update the soft identity if match found
    IF v_match_found THEN
        UPDATE soft_identities
        SET customer_id = v_customer.id,
            match_confidence = v_confidence,
            match_method = v_match_method,
            matched_at = NOW(),
            updated_at = NOW()
        WHERE id = p_soft_identity_id;

        RETURN json_build_object(
            'matched', TRUE,
            'customer_id', v_customer.id,
            'customer_email', v_customer.email,
            'method', v_match_method,
            'confidence', v_confidence
        );
    END IF;

    RETURN json_build_object('matched', FALSE, 'reason', 'no_match_found');
END;
$$ LANGUAGE plpgsql;


-- Function: get_identity_stats
-- Returns identity matching statistics for a merchant
CREATE OR REPLACE FUNCTION get_identity_stats(
    p_merchant_id UUID,
    p_days INTEGER DEFAULT 30
) RETURNS JSON AS $$
DECLARE
    v_total_identities INTEGER;
    v_matched_identities INTEGER;
    v_unmatched_identities INTEGER;
    v_match_rate DECIMAL(5,2);
    v_match_by_method JSON;
    v_signal_breakdown JSON;
BEGIN
    -- Total identities
    SELECT COUNT(*) INTO v_total_identities
    FROM soft_identities
    WHERE merchant_id = p_merchant_id
      AND created_at >= NOW() - (p_days || ' days')::INTERVAL;

    -- Matched identities
    SELECT COUNT(*) INTO v_matched_identities
    FROM soft_identities
    WHERE merchant_id = p_merchant_id
      AND created_at >= NOW() - (p_days || ' days')::INTERVAL
      AND customer_id IS NOT NULL;

    v_unmatched_identities := v_total_identities - v_matched_identities;
    v_match_rate := CASE WHEN v_total_identities > 0
        THEN (v_matched_identities::DECIMAL / v_total_identities * 100)
        ELSE 0 END;

    -- Match by method breakdown
    SELECT json_agg(json_build_object(
        'method', match_method,
        'count', cnt,
        'avg_confidence', avg_conf
    ))
    INTO v_match_by_method
    FROM (
        SELECT match_method,
               COUNT(*) as cnt,
               ROUND(AVG(match_confidence)::DECIMAL, 1) as avg_conf
        FROM soft_identities
        WHERE merchant_id = p_merchant_id
          AND created_at >= NOW() - (p_days || ' days')::INTERVAL
          AND customer_id IS NOT NULL
        GROUP BY match_method
        ORDER BY cnt DESC
    ) t;

    -- Signal type breakdown
    SELECT json_agg(json_build_object(
        'signal_type', signal_type,
        'count', cnt,
        'matched', matched_cnt
    ))
    INTO v_signal_breakdown
    FROM (
        SELECT signal_type,
               COUNT(*) as cnt,
               SUM(CASE WHEN matched_to_customer THEN 1 ELSE 0 END) as matched_cnt
        FROM identity_signals
        WHERE merchant_id = p_merchant_id
          AND timestamp >= NOW() - (p_days || ' days')::INTERVAL
        GROUP BY signal_type
        ORDER BY cnt DESC
    ) t;

    RETURN json_build_object(
        'period_days', p_days,
        'total_visitors', v_total_identities,
        'matched_visitors', v_matched_identities,
        'unmatched_visitors', v_unmatched_identities,
        'match_rate_percent', ROUND(v_match_rate, 1),
        'match_by_method', COALESCE(v_match_by_method, '[]'::JSON),
        'signal_breakdown', COALESCE(v_signal_breakdown, '[]'::JSON)
    );
END;
$$ LANGUAGE plpgsql;


-- Function: capture_identity_signal
-- Captures a new identity signal and attempts matching
CREATE OR REPLACE FUNCTION capture_identity_signal(
    p_merchant_id UUID,
    p_signal_type TEXT,
    p_signal_value TEXT,
    p_rre_cookie_id TEXT DEFAULT NULL,
    p_page_url TEXT DEFAULT NULL,
    p_page_title TEXT DEFAULT NULL,
    p_session_id TEXT DEFAULT NULL,
    p_ip_address INET DEFAULT NULL,
    p_user_agent TEXT DEFAULT NULL,
    p_extra_signals JSONB DEFAULT NULL
) RETURNS JSON AS $$
DECLARE
    v_soft_identity_id UUID;
    v_existing_identity RECORD;
    v_match_result JSON;
BEGIN
    -- Look for existing soft identity with this cookie
    IF p_rre_cookie_id IS NOT NULL THEN
        SELECT * INTO v_existing_identity
        FROM soft_identities
        WHERE merchant_id = p_merchant_id
          AND rre_cookie_id = p_rre_cookie_id
        LIMIT 1;
    END IF;

    IF v_existing_identity IS NULL THEN
        -- Create new soft identity
        INSERT INTO soft_identities (
            merchant_id,
            rre_cookie_id,
            partial_email,
            email_domain,
            full_email_hash,
            url_contact_id,
            utm_email,
            browser_fingerprint,
            ip_address,
            user_agent,
            landing_page
        ) VALUES (
            p_merchant_id,
            p_rre_cookie_id,
            CASE WHEN p_signal_type = 'email_keystroke' THEN p_signal_value ELSE NULL END,
            CASE WHEN p_signal_type = 'email_keystroke' AND p_extra_signals->>'domain' IS NOT NULL
                 THEN p_extra_signals->>'domain' ELSE NULL END,
            CASE WHEN p_signal_type IN ('email_form_submit', 'email_click')
                 THEN encode(sha256(lower(p_signal_value)::bytea), 'hex') ELSE NULL END,
            CASE WHEN p_signal_type = 'url_param' AND p_extra_signals->>'param_name' IN ('k_id', 'contact_id', 'rre_id')
                 THEN p_signal_value ELSE NULL END,
            CASE WHEN p_signal_type = 'url_param' AND p_extra_signals->>'param_name' = 'utm_email'
                 THEN p_signal_value ELSE NULL END,
            p_extra_signals->>'fingerprint',
            p_ip_address,
            p_user_agent,
            p_page_url
        )
        RETURNING id INTO v_soft_identity_id;
    ELSE
        v_soft_identity_id := v_existing_identity.id;

        -- Update existing identity with new signals
        UPDATE soft_identities
        SET
            partial_email = COALESCE(partial_email,
                CASE WHEN p_signal_type = 'email_keystroke' THEN p_signal_value ELSE NULL END),
            email_domain = COALESCE(email_domain,
                CASE WHEN p_signal_type = 'email_keystroke' AND p_extra_signals->>'domain' IS NOT NULL
                     THEN p_extra_signals->>'domain' ELSE NULL END),
            full_email_hash = COALESCE(full_email_hash,
                CASE WHEN p_signal_type IN ('email_form_submit', 'email_click')
                     THEN encode(sha256(lower(p_signal_value)::bytea), 'hex') ELSE NULL END),
            url_contact_id = COALESCE(url_contact_id,
                CASE WHEN p_signal_type = 'url_param' AND p_extra_signals->>'param_name' IN ('k_id', 'contact_id', 'rre_id')
                     THEN p_signal_value ELSE NULL END),
            utm_email = COALESCE(utm_email,
                CASE WHEN p_signal_type = 'url_param' AND p_extra_signals->>'param_name' = 'utm_email'
                     THEN p_signal_value ELSE NULL END),
            last_seen_at = NOW(),
            page_views = page_views + 1,
            updated_at = NOW()
        WHERE id = v_soft_identity_id;
    END IF;

    -- Log the signal
    INSERT INTO identity_signals (
        soft_identity_id,
        merchant_id,
        signal_type,
        signal_value,
        page_url,
        page_title,
        session_id,
        ip_address,
        user_agent
    ) VALUES (
        v_soft_identity_id,
        p_merchant_id,
        p_signal_type,
        p_signal_value,
        p_page_url,
        p_page_title,
        p_session_id,
        p_ip_address,
        p_user_agent
    );

    -- Attempt to match identity to customer
    v_match_result := match_soft_identity_to_customer(v_soft_identity_id);

    -- Update signal with match result if matched
    IF (v_match_result->>'matched')::BOOLEAN THEN
        UPDATE identity_signals
        SET matched_to_customer = TRUE,
            customer_id = (v_match_result->>'customer_id')::UUID
        WHERE soft_identity_id = v_soft_identity_id
          AND created_at >= NOW() - INTERVAL '1 second';
    END IF;

    RETURN json_build_object(
        'soft_identity_id', v_soft_identity_id,
        'is_new', v_existing_identity IS NULL,
        'match_result', v_match_result
    );
END;
$$ LANGUAGE plpgsql;


-- RLS Policies
ALTER TABLE soft_identities ENABLE ROW LEVEL SECURITY;
ALTER TABLE identity_signals ENABLE ROW LEVEL SECURITY;
ALTER TABLE email_link_tracking ENABLE ROW LEVEL SECURITY;

-- Soft identities policies
CREATE POLICY soft_identities_merchant_select ON soft_identities
    FOR SELECT USING (merchant_id = current_setting('app.current_merchant_id', TRUE)::UUID);

CREATE POLICY soft_identities_merchant_insert ON soft_identities
    FOR INSERT WITH CHECK (merchant_id = current_setting('app.current_merchant_id', TRUE)::UUID);

CREATE POLICY soft_identities_merchant_update ON soft_identities
    FOR UPDATE USING (merchant_id = current_setting('app.current_merchant_id', TRUE)::UUID);

-- Identity signals policies
CREATE POLICY identity_signals_merchant_select ON identity_signals
    FOR SELECT USING (merchant_id = current_setting('app.current_merchant_id', TRUE)::UUID);

CREATE POLICY identity_signals_merchant_insert ON identity_signals
    FOR INSERT WITH CHECK (merchant_id = current_setting('app.current_merchant_id', TRUE)::UUID);

-- Email link tracking policies
CREATE POLICY email_link_tracking_merchant_select ON email_link_tracking
    FOR SELECT USING (merchant_id = current_setting('app.current_merchant_id', TRUE)::UUID);

CREATE POLICY email_link_tracking_merchant_insert ON email_link_tracking
    FOR INSERT WITH CHECK (merchant_id = current_setting('app.current_merchant_id', TRUE)::UUID);

CREATE POLICY email_link_tracking_merchant_update ON email_link_tracking
    FOR UPDATE USING (merchant_id = current_setting('app.current_merchant_id', TRUE)::UUID);


-- Comments
COMMENT ON TABLE soft_identities IS 'Probabilistic identity signals for matching anonymous visitors to customers';
COMMENT ON TABLE identity_signals IS 'Audit log of individual identity capture events';
COMMENT ON TABLE email_link_tracking IS 'Tracking table for RRE IDs appended to email links';
COMMENT ON FUNCTION match_soft_identity_to_customer IS 'Attempts to match a soft identity to a known customer using various signals';
COMMENT ON FUNCTION get_identity_stats IS 'Returns identity matching statistics for dashboard';
COMMENT ON FUNCTION capture_identity_signal IS 'Captures a new identity signal and attempts matching';
