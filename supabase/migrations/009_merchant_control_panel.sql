-- =====================================================
-- Migration: 009_merchant_control_panel.sql
-- Purpose: Merchant Control Panel - Self-service UI
-- Phase: 1 (High Priority)
--
-- Tables:
--   - merchant_settings: Recovery mode, max discount, channel toggles
--   - message_templates: Editable templates with versioning
--   - discount_rules: Configurable discount ladder
--   - recovery_feed_events: Real-time activity stream
--
-- Functions:
--   - get_merchant_settings: Get effective settings for merchant
--   - update_merchant_settings: Update settings with validation
--   - get_template: Get template by type and channel
--   - evaluate_discount_rules: Calculate discount for a case
--   - log_recovery_event: Add event to feed
-- =====================================================

-- =====================================================
-- MERCHANT SETTINGS TABLE
-- =====================================================

CREATE TABLE IF NOT EXISTS public.merchant_settings (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    merchant_id UUID NOT NULL,

    -- Recovery Mode
    recovery_mode TEXT NOT NULL DEFAULT 'balanced' CHECK (recovery_mode IN ('aggressive', 'balanced', 'margin')),

    -- Discount Limits
    max_discount_percent DECIMAL(5,2) NOT NULL DEFAULT 20.00 CHECK (max_discount_percent >= 0 AND max_discount_percent <= 100),
    min_cart_value DECIMAL(10,2) DEFAULT 0.00,

    -- Channel Toggles
    email_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    sms_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    whatsapp_enabled BOOLEAN NOT NULL DEFAULT FALSE,

    -- Channel Preferences
    preferred_channel TEXT DEFAULT 'email' CHECK (preferred_channel IN ('email', 'sms', 'whatsapp', 'auto')),

    -- Timing Settings
    first_touch_delay_minutes INTEGER NOT NULL DEFAULT 60 CHECK (first_touch_delay_minutes >= 15),
    max_touches_per_case INTEGER NOT NULL DEFAULT 4 CHECK (max_touches_per_case >= 1 AND max_touches_per_case <= 10),
    touch_spacing_hours INTEGER NOT NULL DEFAULT 24 CHECK (touch_spacing_hours >= 1),

    -- Business Hours
    respect_business_hours BOOLEAN NOT NULL DEFAULT TRUE,
    business_hours_start TIME DEFAULT '09:00',
    business_hours_end TIME DEFAULT '21:00',
    business_timezone TEXT DEFAULT 'Europe/Berlin',

    -- AI Settings
    ai_personalization_enabled BOOLEAN NOT NULL DEFAULT TRUE,
    ai_tone TEXT DEFAULT 'friendly' CHECK (ai_tone IN ('formal', 'friendly', 'casual', 'urgent')),

    -- Metadata
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_by UUID,

    UNIQUE(merchant_id)
);

-- Index for quick merchant lookup
CREATE INDEX IF NOT EXISTS idx_merchant_settings_merchant ON public.merchant_settings(merchant_id);

-- =====================================================
-- MESSAGE TEMPLATES TABLE
-- =====================================================

CREATE TABLE IF NOT EXISTS public.message_templates (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    merchant_id UUID NOT NULL,

    -- Template Identification
    template_type TEXT NOT NULL CHECK (template_type IN (
        'cart_reminder_1', 'cart_reminder_2', 'cart_reminder_3', 'cart_reminder_4',
        'vip_reminder_1', 'vip_reminder_2', 'vip_reminder_3',
        'payment_recovery_1', 'payment_recovery_2',
        'last_chance', 'win_back'
    )),
    channel TEXT NOT NULL CHECK (channel IN ('email', 'sms', 'whatsapp')),

    -- Template Content
    name TEXT NOT NULL,
    subject TEXT, -- For email only
    body TEXT NOT NULL,

    -- For email - HTML version
    html_body TEXT,

    -- Available Variables
    -- {{customer_name}}, {{cart_items}}, {{cart_total}}, {{discount_code}},
    -- {{discount_percent}}, {{shop_name}}, {{recovery_link}}, {{unsubscribe_link}}

    -- Versioning
    version INTEGER NOT NULL DEFAULT 1,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,

    -- Approval Workflow
    status TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'pending_review', 'approved', 'archived')),
    approved_by UUID,
    approved_at TIMESTAMPTZ,

    -- Metadata
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by UUID,

    -- Unique active template per type/channel/merchant
    UNIQUE(merchant_id, template_type, channel, version)
);

-- Indexes for template lookups
CREATE INDEX IF NOT EXISTS idx_message_templates_merchant ON public.message_templates(merchant_id);
CREATE INDEX IF NOT EXISTS idx_message_templates_lookup ON public.message_templates(merchant_id, template_type, channel, is_active);
CREATE INDEX IF NOT EXISTS idx_message_templates_status ON public.message_templates(status);

-- =====================================================
-- DISCOUNT RULES TABLE
-- =====================================================

CREATE TABLE IF NOT EXISTS public.discount_rules (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    merchant_id UUID NOT NULL,

    -- Rule Identification
    name TEXT NOT NULL,
    description TEXT,
    priority INTEGER NOT NULL DEFAULT 100, -- Lower = higher priority

    -- Conditions
    condition_type TEXT NOT NULL CHECK (condition_type IN (
        'cart_value', 'customer_segment', 'time_since_abandon',
        'touch_number', 'recovery_score', 'product_category'
    )),

    -- Condition Values (JSON for flexibility)
    -- cart_value: {"min": 50, "max": 200}
    -- customer_segment: {"segments": ["vip", "returning"]}
    -- time_since_abandon: {"min_hours": 0, "max_hours": 48}
    -- touch_number: {"touch": 2}
    -- recovery_score: {"min": 60, "max": 100}
    -- product_category: {"categories": ["electronics", "fashion"]}
    condition_value JSONB NOT NULL,

    -- Discount Action
    discount_type TEXT NOT NULL CHECK (discount_type IN ('percentage', 'fixed_amount', 'free_shipping')),
    discount_value DECIMAL(10,2) NOT NULL CHECK (discount_value >= 0),

    -- Discount Code Settings
    code_prefix TEXT DEFAULT 'RECOVER',
    code_validity_hours INTEGER DEFAULT 72,
    single_use BOOLEAN DEFAULT TRUE,

    -- Rule Status
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    start_date TIMESTAMPTZ,
    end_date TIMESTAMPTZ,

    -- Usage Limits
    max_uses INTEGER, -- NULL = unlimited
    current_uses INTEGER NOT NULL DEFAULT 0,
    max_uses_per_customer INTEGER DEFAULT 1,

    -- Metadata
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_by UUID
);

-- Indexes for rule evaluation
CREATE INDEX IF NOT EXISTS idx_discount_rules_merchant ON public.discount_rules(merchant_id);
CREATE INDEX IF NOT EXISTS idx_discount_rules_active ON public.discount_rules(merchant_id, is_active, priority);
CREATE INDEX IF NOT EXISTS idx_discount_rules_condition ON public.discount_rules(condition_type);

-- =====================================================
-- RECOVERY FEED EVENTS TABLE
-- =====================================================

CREATE TABLE IF NOT EXISTS public.recovery_feed_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    merchant_id UUID NOT NULL,

    -- Event Classification
    event_type TEXT NOT NULL CHECK (event_type IN (
        'cart_detected', 'case_created', 'message_sent', 'message_opened',
        'link_clicked', 'cart_recovered', 'cart_lost', 'unsubscribed',
        'discount_applied', 'discount_created', 'setting_changed',
        'template_updated', 'rule_triggered', 'compliance_blocked'
    )),

    -- Event Severity/Importance
    importance TEXT NOT NULL DEFAULT 'normal' CHECK (importance IN ('low', 'normal', 'high', 'critical')),

    -- Related Entities
    case_id UUID,
    customer_id UUID,
    customer_email TEXT,
    customer_name TEXT,

    -- Event Details
    title TEXT NOT NULL,
    description TEXT,

    -- Financial Impact
    cart_value DECIMAL(10,2),
    discount_value DECIMAL(10,2),

    -- Channel Information
    channel TEXT CHECK (channel IN ('email', 'sms', 'whatsapp')),

    -- Additional Data (flexible JSON)
    metadata JSONB DEFAULT '{}',

    -- Timestamp
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    -- Read Status (for UI)
    is_read BOOLEAN NOT NULL DEFAULT FALSE,
    read_at TIMESTAMPTZ
);

-- Indexes for feed queries
CREATE INDEX IF NOT EXISTS idx_recovery_feed_merchant ON public.recovery_feed_events(merchant_id);
CREATE INDEX IF NOT EXISTS idx_recovery_feed_time ON public.recovery_feed_events(merchant_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_recovery_feed_type ON public.recovery_feed_events(merchant_id, event_type);
CREATE INDEX IF NOT EXISTS idx_recovery_feed_unread ON public.recovery_feed_events(merchant_id, is_read) WHERE is_read = FALSE;
CREATE INDEX IF NOT EXISTS idx_recovery_feed_case ON public.recovery_feed_events(case_id) WHERE case_id IS NOT NULL;

-- Partition by time for performance (optional, for high-volume)
-- CREATE INDEX IF NOT EXISTS idx_recovery_feed_partition ON public.recovery_feed_events(created_at);

-- =====================================================
-- FUNCTIONS
-- =====================================================

-- Get merchant settings (with defaults)
CREATE OR REPLACE FUNCTION public.get_merchant_settings(p_merchant_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_settings RECORD;
    v_result JSONB;
BEGIN
    SELECT * INTO v_settings
    FROM public.merchant_settings
    WHERE merchant_id = p_merchant_id;

    IF NOT FOUND THEN
        -- Return defaults if no settings exist
        RETURN jsonb_build_object(
            'merchant_id', p_merchant_id,
            'recovery_mode', 'balanced',
            'max_discount_percent', 20.00,
            'min_cart_value', 0.00,
            'email_enabled', true,
            'sms_enabled', true,
            'whatsapp_enabled', false,
            'preferred_channel', 'email',
            'first_touch_delay_minutes', 60,
            'max_touches_per_case', 4,
            'touch_spacing_hours', 24,
            'respect_business_hours', true,
            'business_hours_start', '09:00',
            'business_hours_end', '21:00',
            'business_timezone', 'Europe/Berlin',
            'ai_personalization_enabled', true,
            'ai_tone', 'friendly',
            'is_default', true
        );
    END IF;

    RETURN jsonb_build_object(
        'merchant_id', v_settings.merchant_id,
        'recovery_mode', v_settings.recovery_mode,
        'max_discount_percent', v_settings.max_discount_percent,
        'min_cart_value', v_settings.min_cart_value,
        'email_enabled', v_settings.email_enabled,
        'sms_enabled', v_settings.sms_enabled,
        'whatsapp_enabled', v_settings.whatsapp_enabled,
        'preferred_channel', v_settings.preferred_channel,
        'first_touch_delay_minutes', v_settings.first_touch_delay_minutes,
        'max_touches_per_case', v_settings.max_touches_per_case,
        'touch_spacing_hours', v_settings.touch_spacing_hours,
        'respect_business_hours', v_settings.respect_business_hours,
        'business_hours_start', v_settings.business_hours_start::TEXT,
        'business_hours_end', v_settings.business_hours_end::TEXT,
        'business_timezone', v_settings.business_timezone,
        'ai_personalization_enabled', v_settings.ai_personalization_enabled,
        'ai_tone', v_settings.ai_tone,
        'updated_at', v_settings.updated_at,
        'is_default', false
    );
END;
$$;

-- Update merchant settings
CREATE OR REPLACE FUNCTION public.update_merchant_settings(
    p_merchant_id UUID,
    p_settings JSONB,
    p_updated_by UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_result RECORD;
BEGIN
    INSERT INTO public.merchant_settings (
        merchant_id,
        recovery_mode,
        max_discount_percent,
        min_cart_value,
        email_enabled,
        sms_enabled,
        whatsapp_enabled,
        preferred_channel,
        first_touch_delay_minutes,
        max_touches_per_case,
        touch_spacing_hours,
        respect_business_hours,
        business_hours_start,
        business_hours_end,
        business_timezone,
        ai_personalization_enabled,
        ai_tone,
        updated_by
    )
    VALUES (
        p_merchant_id,
        COALESCE(p_settings->>'recovery_mode', 'balanced'),
        COALESCE((p_settings->>'max_discount_percent')::DECIMAL, 20.00),
        COALESCE((p_settings->>'min_cart_value')::DECIMAL, 0.00),
        COALESCE((p_settings->>'email_enabled')::BOOLEAN, TRUE),
        COALESCE((p_settings->>'sms_enabled')::BOOLEAN, TRUE),
        COALESCE((p_settings->>'whatsapp_enabled')::BOOLEAN, FALSE),
        COALESCE(p_settings->>'preferred_channel', 'email'),
        COALESCE((p_settings->>'first_touch_delay_minutes')::INTEGER, 60),
        COALESCE((p_settings->>'max_touches_per_case')::INTEGER, 4),
        COALESCE((p_settings->>'touch_spacing_hours')::INTEGER, 24),
        COALESCE((p_settings->>'respect_business_hours')::BOOLEAN, TRUE),
        COALESCE((p_settings->>'business_hours_start')::TIME, '09:00'),
        COALESCE((p_settings->>'business_hours_end')::TIME, '21:00'),
        COALESCE(p_settings->>'business_timezone', 'Europe/Berlin'),
        COALESCE((p_settings->>'ai_personalization_enabled')::BOOLEAN, TRUE),
        COALESCE(p_settings->>'ai_tone', 'friendly'),
        p_updated_by
    )
    ON CONFLICT (merchant_id) DO UPDATE SET
        recovery_mode = COALESCE(EXCLUDED.recovery_mode, merchant_settings.recovery_mode),
        max_discount_percent = COALESCE(EXCLUDED.max_discount_percent, merchant_settings.max_discount_percent),
        min_cart_value = COALESCE(EXCLUDED.min_cart_value, merchant_settings.min_cart_value),
        email_enabled = COALESCE(EXCLUDED.email_enabled, merchant_settings.email_enabled),
        sms_enabled = COALESCE(EXCLUDED.sms_enabled, merchant_settings.sms_enabled),
        whatsapp_enabled = COALESCE(EXCLUDED.whatsapp_enabled, merchant_settings.whatsapp_enabled),
        preferred_channel = COALESCE(EXCLUDED.preferred_channel, merchant_settings.preferred_channel),
        first_touch_delay_minutes = COALESCE(EXCLUDED.first_touch_delay_minutes, merchant_settings.first_touch_delay_minutes),
        max_touches_per_case = COALESCE(EXCLUDED.max_touches_per_case, merchant_settings.max_touches_per_case),
        touch_spacing_hours = COALESCE(EXCLUDED.touch_spacing_hours, merchant_settings.touch_spacing_hours),
        respect_business_hours = COALESCE(EXCLUDED.respect_business_hours, merchant_settings.respect_business_hours),
        business_hours_start = COALESCE(EXCLUDED.business_hours_start, merchant_settings.business_hours_start),
        business_hours_end = COALESCE(EXCLUDED.business_hours_end, merchant_settings.business_hours_end),
        business_timezone = COALESCE(EXCLUDED.business_timezone, merchant_settings.business_timezone),
        ai_personalization_enabled = COALESCE(EXCLUDED.ai_personalization_enabled, merchant_settings.ai_personalization_enabled),
        ai_tone = COALESCE(EXCLUDED.ai_tone, merchant_settings.ai_tone),
        updated_at = NOW(),
        updated_by = EXCLUDED.updated_by
    RETURNING * INTO v_result;

    -- Log the setting change
    INSERT INTO public.recovery_feed_events (
        merchant_id,
        event_type,
        importance,
        title,
        description,
        metadata
    ) VALUES (
        p_merchant_id,
        'setting_changed',
        'normal',
        'Settings Updated',
        'Merchant settings were updated',
        p_settings
    );

    RETURN public.get_merchant_settings(p_merchant_id);
END;
$$;

-- Get active template for type and channel
CREATE OR REPLACE FUNCTION public.get_template(
    p_merchant_id UUID,
    p_template_type TEXT,
    p_channel TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_template RECORD;
BEGIN
    SELECT * INTO v_template
    FROM public.message_templates
    WHERE merchant_id = p_merchant_id
      AND template_type = p_template_type
      AND channel = p_channel
      AND is_active = TRUE
      AND status = 'approved'
    ORDER BY version DESC
    LIMIT 1;

    IF NOT FOUND THEN
        -- Return NULL if no template exists (will use system default)
        RETURN NULL;
    END IF;

    RETURN jsonb_build_object(
        'id', v_template.id,
        'template_type', v_template.template_type,
        'channel', v_template.channel,
        'name', v_template.name,
        'subject', v_template.subject,
        'body', v_template.body,
        'html_body', v_template.html_body,
        'version', v_template.version
    );
END;
$$;

-- Save template (create new version)
CREATE OR REPLACE FUNCTION public.save_template(
    p_merchant_id UUID,
    p_template_type TEXT,
    p_channel TEXT,
    p_name TEXT,
    p_subject TEXT,
    p_body TEXT,
    p_html_body TEXT DEFAULT NULL,
    p_created_by UUID DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_version INTEGER;
    v_template_id UUID;
BEGIN
    -- Deactivate previous versions
    UPDATE public.message_templates
    SET is_active = FALSE
    WHERE merchant_id = p_merchant_id
      AND template_type = p_template_type
      AND channel = p_channel;

    -- Get next version number
    SELECT COALESCE(MAX(version), 0) + 1 INTO v_version
    FROM public.message_templates
    WHERE merchant_id = p_merchant_id
      AND template_type = p_template_type
      AND channel = p_channel;

    -- Insert new version
    INSERT INTO public.message_templates (
        merchant_id,
        template_type,
        channel,
        name,
        subject,
        body,
        html_body,
        version,
        is_active,
        status,
        created_by
    ) VALUES (
        p_merchant_id,
        p_template_type,
        p_channel,
        p_name,
        p_subject,
        p_body,
        p_html_body,
        v_version,
        TRUE,
        'approved', -- Auto-approve for now
        p_created_by
    )
    RETURNING id INTO v_template_id;

    -- Log the template update
    INSERT INTO public.recovery_feed_events (
        merchant_id,
        event_type,
        importance,
        title,
        description,
        metadata
    ) VALUES (
        p_merchant_id,
        'template_updated',
        'normal',
        'Template Updated',
        format('Updated %s template for %s (v%s)', p_template_type, p_channel, v_version),
        jsonb_build_object(
            'template_id', v_template_id,
            'template_type', p_template_type,
            'channel', p_channel,
            'version', v_version
        )
    );

    RETURN v_template_id;
END;
$$;

-- Evaluate discount rules for a case
CREATE OR REPLACE FUNCTION public.evaluate_discount_rules(
    p_merchant_id UUID,
    p_cart_value DECIMAL,
    p_customer_segment TEXT DEFAULT 'standard',
    p_hours_since_abandon INTEGER DEFAULT 0,
    p_touch_number INTEGER DEFAULT 1,
    p_recovery_score INTEGER DEFAULT 50,
    p_product_categories TEXT[] DEFAULT ARRAY[]::TEXT[]
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_rule RECORD;
    v_matched_rule RECORD;
    v_condition_met BOOLEAN;
    v_settings JSONB;
    v_max_discount DECIMAL;
BEGIN
    -- Get merchant settings for max discount limit
    v_settings := public.get_merchant_settings(p_merchant_id);
    v_max_discount := (v_settings->>'max_discount_percent')::DECIMAL;

    -- Loop through active rules by priority
    FOR v_rule IN
        SELECT *
        FROM public.discount_rules
        WHERE merchant_id = p_merchant_id
          AND is_active = TRUE
          AND (start_date IS NULL OR start_date <= NOW())
          AND (end_date IS NULL OR end_date >= NOW())
          AND (max_uses IS NULL OR current_uses < max_uses)
        ORDER BY priority ASC
    LOOP
        v_condition_met := FALSE;

        -- Evaluate condition based on type
        CASE v_rule.condition_type
            WHEN 'cart_value' THEN
                v_condition_met := (
                    p_cart_value >= COALESCE((v_rule.condition_value->>'min')::DECIMAL, 0) AND
                    p_cart_value <= COALESCE((v_rule.condition_value->>'max')::DECIMAL, 999999)
                );

            WHEN 'customer_segment' THEN
                v_condition_met := p_customer_segment = ANY(
                    ARRAY(SELECT jsonb_array_elements_text(v_rule.condition_value->'segments'))
                );

            WHEN 'time_since_abandon' THEN
                v_condition_met := (
                    p_hours_since_abandon >= COALESCE((v_rule.condition_value->>'min_hours')::INTEGER, 0) AND
                    p_hours_since_abandon <= COALESCE((v_rule.condition_value->>'max_hours')::INTEGER, 999999)
                );

            WHEN 'touch_number' THEN
                v_condition_met := p_touch_number = (v_rule.condition_value->>'touch')::INTEGER;

            WHEN 'recovery_score' THEN
                v_condition_met := (
                    p_recovery_score >= COALESCE((v_rule.condition_value->>'min')::INTEGER, 0) AND
                    p_recovery_score <= COALESCE((v_rule.condition_value->>'max')::INTEGER, 100)
                );

            WHEN 'product_category' THEN
                v_condition_met := p_product_categories && ARRAY(
                    SELECT jsonb_array_elements_text(v_rule.condition_value->'categories')
                );
        END CASE;

        IF v_condition_met THEN
            v_matched_rule := v_rule;
            EXIT; -- Use first matching rule (highest priority)
        END IF;
    END LOOP;

    -- No rule matched
    IF v_matched_rule IS NULL THEN
        RETURN jsonb_build_object(
            'has_discount', false,
            'reason', 'No matching discount rule'
        );
    END IF;

    -- Cap discount at merchant max
    DECLARE
        v_final_discount DECIMAL;
        v_discount_type TEXT := v_matched_rule.discount_type;
    BEGIN
        IF v_discount_type = 'percentage' THEN
            v_final_discount := LEAST(v_matched_rule.discount_value, v_max_discount);
        ELSE
            v_final_discount := v_matched_rule.discount_value;
        END IF;

        RETURN jsonb_build_object(
            'has_discount', true,
            'rule_id', v_matched_rule.id,
            'rule_name', v_matched_rule.name,
            'discount_type', v_discount_type,
            'discount_value', v_final_discount,
            'code_prefix', v_matched_rule.code_prefix,
            'code_validity_hours', v_matched_rule.code_validity_hours,
            'single_use', v_matched_rule.single_use
        );
    END;
END;
$$;

-- Log recovery event to feed
CREATE OR REPLACE FUNCTION public.log_recovery_event(
    p_merchant_id UUID,
    p_event_type TEXT,
    p_title TEXT,
    p_description TEXT DEFAULT NULL,
    p_importance TEXT DEFAULT 'normal',
    p_case_id UUID DEFAULT NULL,
    p_customer_id UUID DEFAULT NULL,
    p_customer_email TEXT DEFAULT NULL,
    p_customer_name TEXT DEFAULT NULL,
    p_cart_value DECIMAL DEFAULT NULL,
    p_discount_value DECIMAL DEFAULT NULL,
    p_channel TEXT DEFAULT NULL,
    p_metadata JSONB DEFAULT '{}'
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_event_id UUID;
BEGIN
    INSERT INTO public.recovery_feed_events (
        merchant_id,
        event_type,
        importance,
        case_id,
        customer_id,
        customer_email,
        customer_name,
        title,
        description,
        cart_value,
        discount_value,
        channel,
        metadata
    ) VALUES (
        p_merchant_id,
        p_event_type,
        p_importance,
        p_case_id,
        p_customer_id,
        p_customer_email,
        p_customer_name,
        p_title,
        p_description,
        p_cart_value,
        p_discount_value,
        p_channel,
        p_metadata
    )
    RETURNING id INTO v_event_id;

    RETURN v_event_id;
END;
$$;

-- =====================================================
-- VIEWS
-- =====================================================

-- Recovery feed view with formatting
CREATE OR REPLACE VIEW public.v_recovery_feed AS
SELECT
    id,
    merchant_id,
    event_type,
    importance,
    case_id,
    customer_email,
    COALESCE(customer_name, SPLIT_PART(customer_email, '@', 1)) as display_name,
    title,
    description,
    cart_value,
    discount_value,
    channel,
    metadata,
    created_at,
    is_read,
    -- Time formatting
    CASE
        WHEN created_at > NOW() - INTERVAL '1 minute' THEN 'Just now'
        WHEN created_at > NOW() - INTERVAL '1 hour' THEN EXTRACT(MINUTE FROM NOW() - created_at)::TEXT || 'm ago'
        WHEN created_at > NOW() - INTERVAL '24 hours' THEN EXTRACT(HOUR FROM NOW() - created_at)::TEXT || 'h ago'
        WHEN created_at > NOW() - INTERVAL '7 days' THEN EXTRACT(DAY FROM NOW() - created_at)::TEXT || 'd ago'
        ELSE TO_CHAR(created_at, 'Mon DD')
    END as time_ago,
    -- Icon mapping
    CASE event_type
        WHEN 'cart_detected' THEN 'shopping-cart'
        WHEN 'case_created' THEN 'folder-plus'
        WHEN 'message_sent' THEN 'paper-plane'
        WHEN 'message_opened' THEN 'envelope-open'
        WHEN 'link_clicked' THEN 'mouse-pointer'
        WHEN 'cart_recovered' THEN 'check-circle'
        WHEN 'cart_lost' THEN 'times-circle'
        WHEN 'unsubscribed' THEN 'user-minus'
        WHEN 'discount_applied' THEN 'tag'
        WHEN 'discount_created' THEN 'ticket-alt'
        WHEN 'setting_changed' THEN 'cog'
        WHEN 'template_updated' THEN 'file-alt'
        WHEN 'rule_triggered' THEN 'bolt'
        WHEN 'compliance_blocked' THEN 'shield-alt'
        ELSE 'info-circle'
    END as icon,
    -- Color mapping
    CASE event_type
        WHEN 'cart_recovered' THEN 'green'
        WHEN 'cart_lost' THEN 'red'
        WHEN 'compliance_blocked' THEN 'red'
        WHEN 'unsubscribed' THEN 'amber'
        WHEN 'message_sent' THEN 'blue'
        WHEN 'discount_applied' THEN 'purple'
        ELSE 'slate'
    END as color
FROM public.recovery_feed_events
ORDER BY created_at DESC;

-- Template overview
CREATE OR REPLACE VIEW public.v_template_overview AS
SELECT
    merchant_id,
    template_type,
    channel,
    COUNT(*) as total_versions,
    MAX(version) as current_version,
    MAX(CASE WHEN is_active THEN name END) as active_name,
    MAX(CASE WHEN is_active THEN updated_at END) as last_updated,
    BOOL_OR(is_active) as has_active_version
FROM public.message_templates
GROUP BY merchant_id, template_type, channel;

-- Discount rules summary
CREATE OR REPLACE VIEW public.v_discount_rules_summary AS
SELECT
    merchant_id,
    COUNT(*) as total_rules,
    COUNT(*) FILTER (WHERE is_active) as active_rules,
    SUM(current_uses) as total_uses,
    AVG(discount_value) FILTER (WHERE discount_type = 'percentage') as avg_discount_percent
FROM public.discount_rules
GROUP BY merchant_id;

-- =====================================================
-- ROW LEVEL SECURITY
-- =====================================================

ALTER TABLE public.merchant_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.message_templates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.discount_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recovery_feed_events ENABLE ROW LEVEL SECURITY;

-- Service role policies (full access for n8n workflows)
CREATE POLICY "service_role_merchant_settings" ON public.merchant_settings
    FOR ALL TO service_role USING (true) WITH CHECK (true);

CREATE POLICY "service_role_message_templates" ON public.message_templates
    FOR ALL TO service_role USING (true) WITH CHECK (true);

CREATE POLICY "service_role_discount_rules" ON public.discount_rules
    FOR ALL TO service_role USING (true) WITH CHECK (true);

CREATE POLICY "service_role_recovery_feed_events" ON public.recovery_feed_events
    FOR ALL TO service_role USING (true) WITH CHECK (true);

-- =====================================================
-- DEFAULT TEMPLATES (SEED DATA)
-- =====================================================

-- Insert default templates for demonstration
-- These would be used when merchant doesn't have custom templates

CREATE TABLE IF NOT EXISTS public.default_templates (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    template_type TEXT NOT NULL,
    channel TEXT NOT NULL,
    name TEXT NOT NULL,
    subject TEXT,
    body TEXT NOT NULL,
    html_body TEXT,
    UNIQUE(template_type, channel)
);

INSERT INTO public.default_templates (template_type, channel, name, subject, body) VALUES
-- Email templates
('cart_reminder_1', 'email', 'Gentle Reminder',
 'Did you forget something?',
 E'Hi {{customer_name}},\n\nWe noticed you left some items in your cart. Your {{cart_items}} are waiting for you!\n\nComplete your order: {{recovery_link}}\n\nBest,\n{{shop_name}}'),

('cart_reminder_2', 'email', 'Still Interested?',
 'Your cart is waiting - here''s {{discount_percent}}% off',
 E'Hi {{customer_name}},\n\nWe noticed you haven''t completed your purchase yet.\n\nUse code {{discount_code}} for {{discount_percent}}% off your order of {{cart_total}}.\n\nShop now: {{recovery_link}}\n\nBest,\n{{shop_name}}'),

('cart_reminder_3', 'email', 'Last Chance',
 'Final reminder: Your cart expires soon',
 E'Hi {{customer_name}},\n\nThis is your final reminder - your cart with {{cart_items}} will expire soon.\n\nDon''t miss out! {{recovery_link}}\n\n{{shop_name}}'),

-- SMS templates
('cart_reminder_1', 'sms', 'SMS Reminder',
 NULL,
 E'Hi {{customer_name}}! You left items in your cart at {{shop_name}}. Complete your order: {{recovery_link}}'),

('cart_reminder_2', 'sms', 'SMS Discount',
 NULL,
 E'{{customer_name}}, your cart is waiting! Use {{discount_code}} for {{discount_percent}}% off. Shop: {{recovery_link}}'),

-- WhatsApp templates
('cart_reminder_1', 'whatsapp', 'WhatsApp Reminder',
 NULL,
 E'Hi {{customer_name}}! We noticed you left some items in your cart at {{shop_name}}. Would you like to complete your purchase?\n\n{{recovery_link}}')

ON CONFLICT (template_type, channel) DO NOTHING;

-- =====================================================
-- GRANTS
-- =====================================================

GRANT ALL ON public.merchant_settings TO service_role;
GRANT ALL ON public.message_templates TO service_role;
GRANT ALL ON public.discount_rules TO service_role;
GRANT ALL ON public.recovery_feed_events TO service_role;
GRANT ALL ON public.default_templates TO service_role;
GRANT ALL ON public.v_recovery_feed TO service_role;
GRANT ALL ON public.v_template_overview TO service_role;
GRANT ALL ON public.v_discount_rules_summary TO service_role;
