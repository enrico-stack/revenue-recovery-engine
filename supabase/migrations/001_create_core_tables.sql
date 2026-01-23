-- Revenue Recovery Engine - Core Tables Migration
-- ================================================
-- Run this migration in your Supabase SQL Editor or via CLI

-- Enable UUID extension if not already enabled
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- ============================================
-- 1. CUSTOMERS TABLE
-- Unified customer profiles with platform IDs
-- ============================================
CREATE TABLE public.customers (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),

    -- Contact Information
    email TEXT,
    phone TEXT,
    first_name TEXT,
    last_name TEXT,

    -- Platform IDs (for unified lookup)
    shopify_customer_id TEXT,
    woocommerce_customer_id TEXT,
    stripe_customer_id TEXT,

    -- Customer Tier & Value
    tier TEXT DEFAULT 'standard' CHECK (tier IN ('standard', 'vip', 'premium')),
    lifetime_value DECIMAL(12,2) DEFAULT 0,
    total_orders INTEGER DEFAULT 0,
    total_recoveries INTEGER DEFAULT 0,

    -- Communication Preferences
    email_opt_in BOOLEAN DEFAULT true,
    sms_opt_in BOOLEAN DEFAULT false,
    whatsapp_opt_in BOOLEAN DEFAULT false,

    -- Metadata
    first_seen_at TIMESTAMPTZ DEFAULT NOW(),
    last_seen_at TIMESTAMPTZ DEFAULT NOW(),
    last_order_at TIMESTAMPTZ,
    tags TEXT[] DEFAULT '{}',
    metadata JSONB DEFAULT '{}',

    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW(),

    -- Constraints
    CONSTRAINT customers_has_contact CHECK (email IS NOT NULL OR phone IS NOT NULL)
);

-- Indexes for customer lookup
CREATE INDEX idx_customers_email ON public.customers(email) WHERE email IS NOT NULL;
CREATE INDEX idx_customers_phone ON public.customers(phone) WHERE phone IS NOT NULL;
CREATE INDEX idx_customers_shopify_id ON public.customers(shopify_customer_id) WHERE shopify_customer_id IS NOT NULL;
CREATE INDEX idx_customers_woocommerce_id ON public.customers(woocommerce_customer_id) WHERE woocommerce_customer_id IS NOT NULL;
CREATE INDEX idx_customers_stripe_id ON public.customers(stripe_customer_id) WHERE stripe_customer_id IS NOT NULL;
CREATE INDEX idx_customers_tier ON public.customers(tier);

-- ============================================
-- 2. RECOVERY_CASES TABLE
-- Active recovery attempts with full context
-- ============================================
CREATE TABLE public.recovery_cases (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    customer_id UUID NOT NULL REFERENCES public.customers(id) ON DELETE CASCADE,

    -- Case Classification
    case_type TEXT NOT NULL CHECK (case_type IN ('abandoned_cart', 'payment_failure', 'browse_abandonment')),
    source_platform TEXT NOT NULL CHECK (source_platform IN ('shopify', 'woocommerce', 'stripe', 'website')),
    status TEXT DEFAULT 'active' CHECK (status IN ('active', 'paused', 'recovered', 'expired', 'cancelled')),

    -- Original Event Data
    source_event_id TEXT,  -- Cart ID, Checkout ID, or Invoice ID
    cart_data JSONB DEFAULT '{}',  -- Full cart contents
    cart_value DECIMAL(12,2) NOT NULL DEFAULT 0,
    cart_currency TEXT DEFAULT 'EUR',

    -- Recovery Scoring
    recovery_score DECIMAL(5,2),  -- 0-100 AI-calculated score
    score_factors JSONB DEFAULT '{}',  -- Breakdown of scoring

    -- Sequence Progress
    sequence_type TEXT DEFAULT 'standard' CHECK (sequence_type IN ('standard', 'vip', 'payment_failure', 'browse')),
    current_step INTEGER DEFAULT 0,
    max_steps INTEGER DEFAULT 4,

    -- Discount Ladder
    current_discount_percent INTEGER DEFAULT 0,
    max_discount_percent INTEGER DEFAULT 15,
    discount_code_used TEXT,

    -- Timing
    abandoned_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    next_action_at TIMESTAMPTZ,
    last_contacted_at TIMESTAMPTZ,
    recovered_at TIMESTAMPTZ,
    expires_at TIMESTAMPTZ,

    -- Recovery Attribution
    recovered_order_id TEXT,
    recovered_order_value DECIMAL(12,2),
    recovery_channel TEXT,  -- Which channel converted

    -- Metadata
    notes TEXT,
    metadata JSONB DEFAULT '{}',

    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Indexes for recovery case queries
CREATE INDEX idx_recovery_cases_customer ON public.recovery_cases(customer_id);
CREATE INDEX idx_recovery_cases_status ON public.recovery_cases(status);
CREATE INDEX idx_recovery_cases_next_action ON public.recovery_cases(next_action_at) WHERE status = 'active';
CREATE INDEX idx_recovery_cases_type ON public.recovery_cases(case_type);
CREATE INDEX idx_recovery_cases_source_event ON public.recovery_cases(source_event_id);
CREATE INDEX idx_recovery_cases_abandoned_at ON public.recovery_cases(abandoned_at);

-- ============================================
-- 3. TOUCHPOINTS TABLE
-- All communications for dedup and analytics
-- ============================================
CREATE TABLE public.touchpoints (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    recovery_case_id UUID NOT NULL REFERENCES public.recovery_cases(id) ON DELETE CASCADE,
    customer_id UUID NOT NULL REFERENCES public.customers(id) ON DELETE CASCADE,

    -- Channel & Message
    channel TEXT NOT NULL CHECK (channel IN ('email', 'sms', 'whatsapp', 'chatbot', 'slack', 'phone_call')),
    message_type TEXT NOT NULL,  -- 'reminder_1', 'discount_offer', 'payment_update', etc.
    template_id TEXT,

    -- Content
    subject TEXT,
    content_preview TEXT,

    -- Delivery Status
    status TEXT DEFAULT 'pending' CHECK (status IN ('pending', 'sent', 'delivered', 'opened', 'clicked', 'failed', 'bounced')),
    external_message_id TEXT,  -- SendGrid/Twilio message ID

    -- Engagement Tracking
    sent_at TIMESTAMPTZ,
    delivered_at TIMESTAMPTZ,
    opened_at TIMESTAMPTZ,
    clicked_at TIMESTAMPTZ,

    -- Discount Offered
    discount_code TEXT,
    discount_percent INTEGER,

    -- Metadata
    metadata JSONB DEFAULT '{}',
    error_message TEXT,

    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Indexes for touchpoint queries
CREATE INDEX idx_touchpoints_case ON public.touchpoints(recovery_case_id);
CREATE INDEX idx_touchpoints_customer ON public.touchpoints(customer_id);
CREATE INDEX idx_touchpoints_channel ON public.touchpoints(channel);
CREATE INDEX idx_touchpoints_customer_channel_time ON public.touchpoints(customer_id, channel, sent_at);
CREATE INDEX idx_touchpoints_status ON public.touchpoints(status);

-- ============================================
-- 4. CHATBOT_SESSIONS TABLE
-- AI conversation logs and outcomes
-- ============================================
CREATE TABLE public.chatbot_sessions (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    recovery_case_id UUID REFERENCES public.recovery_cases(id) ON DELETE SET NULL,
    customer_id UUID NOT NULL REFERENCES public.customers(id) ON DELETE CASCADE,

    -- Session Info
    session_source TEXT DEFAULT 'website' CHECK (session_source IN ('website', 'whatsapp', 'sms', 'email_reply')),
    status TEXT DEFAULT 'active' CHECK (status IN ('active', 'completed', 'escalated', 'abandoned')),

    -- Conversation
    messages JSONB DEFAULT '[]',  -- Array of {role, content, timestamp}
    message_count INTEGER DEFAULT 0,

    -- Objections & Outcomes
    objections_detected TEXT[] DEFAULT '{}',  -- ['price', 'shipping', 'size', 'timing']
    objections_resolved TEXT[] DEFAULT '{}',
    discount_offered TEXT,
    discount_accepted BOOLEAN,

    -- Resolution
    outcome TEXT CHECK (outcome IN ('recovered', 'discount_given', 'escalated', 'no_action', 'abandoned')),
    escalated_to TEXT,  -- 'telegram', 'slack', 'email'
    escalation_reason TEXT,

    -- Timing
    started_at TIMESTAMPTZ DEFAULT NOW(),
    last_message_at TIMESTAMPTZ DEFAULT NOW(),
    ended_at TIMESTAMPTZ,

    -- AI Metrics
    ai_model TEXT DEFAULT 'gpt-5-mini',
    total_tokens INTEGER DEFAULT 0,

    metadata JSONB DEFAULT '{}',

    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Indexes for chatbot sessions
CREATE INDEX idx_chatbot_sessions_customer ON public.chatbot_sessions(customer_id);
CREATE INDEX idx_chatbot_sessions_case ON public.chatbot_sessions(recovery_case_id);
CREATE INDEX idx_chatbot_sessions_status ON public.chatbot_sessions(status);
CREATE INDEX idx_chatbot_sessions_outcome ON public.chatbot_sessions(outcome);

-- ============================================
-- 5. DISCOUNT_CODES TABLE
-- Generated codes with usage tracking
-- ============================================
CREATE TABLE public.discount_codes (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    recovery_case_id UUID REFERENCES public.recovery_cases(id) ON DELETE SET NULL,
    customer_id UUID REFERENCES public.customers(id) ON DELETE SET NULL,

    -- Code Details
    code TEXT NOT NULL UNIQUE,
    platform TEXT NOT NULL CHECK (platform IN ('shopify', 'woocommerce', 'both')),
    discount_type TEXT DEFAULT 'percentage' CHECK (discount_type IN ('percentage', 'fixed', 'free_shipping')),
    discount_value DECIMAL(10,2) NOT NULL,

    -- Conditions
    minimum_order_value DECIMAL(10,2),
    max_uses INTEGER DEFAULT 1,
    single_use_per_customer BOOLEAN DEFAULT true,

    -- Validity
    valid_from TIMESTAMPTZ DEFAULT NOW(),
    valid_until TIMESTAMPTZ,

    -- Usage Tracking
    times_used INTEGER DEFAULT 0,
    status TEXT DEFAULT 'active' CHECK (status IN ('active', 'used', 'expired', 'revoked')),

    -- Platform Sync
    shopify_price_rule_id TEXT,
    woocommerce_coupon_id TEXT,
    synced_at TIMESTAMPTZ,

    -- Attribution
    used_order_id TEXT,
    used_at TIMESTAMPTZ,

    metadata JSONB DEFAULT '{}',

    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Indexes for discount codes
CREATE INDEX idx_discount_codes_code ON public.discount_codes(code);
CREATE INDEX idx_discount_codes_case ON public.discount_codes(recovery_case_id);
CREATE INDEX idx_discount_codes_customer ON public.discount_codes(customer_id);
CREATE INDEX idx_discount_codes_status ON public.discount_codes(status);

-- ============================================
-- 6. DAILY_REVENUE_STATS TABLE
-- Aggregated metrics for reporting
-- ============================================
CREATE TABLE public.daily_revenue_stats (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    stat_date DATE NOT NULL UNIQUE,

    -- Volume Metrics
    total_abandoned_carts INTEGER DEFAULT 0,
    total_payment_failures INTEGER DEFAULT 0,
    total_browse_abandonments INTEGER DEFAULT 0,

    -- Value Metrics
    abandoned_cart_value DECIMAL(14,2) DEFAULT 0,
    payment_failure_value DECIMAL(14,2) DEFAULT 0,

    -- Recovery Metrics
    recoveries_attempted INTEGER DEFAULT 0,
    recoveries_successful INTEGER DEFAULT 0,
    recovered_revenue DECIMAL(14,2) DEFAULT 0,

    -- By Channel - Email
    email_sent INTEGER DEFAULT 0,
    email_opened INTEGER DEFAULT 0,
    email_clicked INTEGER DEFAULT 0,
    email_recovered INTEGER DEFAULT 0,
    email_recovered_value DECIMAL(14,2) DEFAULT 0,

    -- By Channel - SMS
    sms_sent INTEGER DEFAULT 0,
    sms_delivered INTEGER DEFAULT 0,
    sms_recovered INTEGER DEFAULT 0,
    sms_recovered_value DECIMAL(14,2) DEFAULT 0,

    -- By Channel - WhatsApp
    whatsapp_sent INTEGER DEFAULT 0,
    whatsapp_delivered INTEGER DEFAULT 0,
    whatsapp_recovered INTEGER DEFAULT 0,
    whatsapp_recovered_value DECIMAL(14,2) DEFAULT 0,

    -- By Channel - Chatbot
    chatbot_sessions INTEGER DEFAULT 0,
    chatbot_resolved INTEGER DEFAULT 0,
    chatbot_recovered INTEGER DEFAULT 0,
    chatbot_recovered_value DECIMAL(14,2) DEFAULT 0,

    -- Discount Metrics
    discounts_generated INTEGER DEFAULT 0,
    discounts_used INTEGER DEFAULT 0,
    discount_value_given DECIMAL(14,2) DEFAULT 0,

    -- VIP Metrics
    vip_carts_abandoned INTEGER DEFAULT 0,
    vip_carts_recovered INTEGER DEFAULT 0,
    vip_recovered_value DECIMAL(14,2) DEFAULT 0,

    -- Calculated Rates (updated by aggregator)
    overall_recovery_rate DECIMAL(5,2),  -- Percentage
    email_recovery_rate DECIMAL(5,2),
    average_recovery_value DECIMAL(10,2),

    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Index for date queries
CREATE INDEX idx_daily_revenue_stats_date ON public.daily_revenue_stats(stat_date);

-- ============================================
-- TRIGGERS: Auto-update updated_at
-- ============================================
CREATE OR REPLACE FUNCTION update_updated_at_column()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER update_customers_updated_at
    BEFORE UPDATE ON public.customers
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

CREATE TRIGGER update_recovery_cases_updated_at
    BEFORE UPDATE ON public.recovery_cases
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

CREATE TRIGGER update_touchpoints_updated_at
    BEFORE UPDATE ON public.touchpoints
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

CREATE TRIGGER update_chatbot_sessions_updated_at
    BEFORE UPDATE ON public.chatbot_sessions
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

CREATE TRIGGER update_discount_codes_updated_at
    BEFORE UPDATE ON public.discount_codes
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

CREATE TRIGGER update_daily_revenue_stats_updated_at
    BEFORE UPDATE ON public.daily_revenue_stats
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

-- Success message
DO $$
BEGIN
    RAISE NOTICE 'Revenue Recovery Engine core tables created successfully!';
END $$;
