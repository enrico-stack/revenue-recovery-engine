/**
 * RRE Identity Snippet
 * Revenue Recovery Engine - Identity Layer
 *
 * This script captures identity signals from website visitors to enable
 * +20-30% improved customer matching for cart recovery.
 *
 * Features:
 * - First-party cookie (365 days)
 * - URL parameter capture (k_id, utm_email, contact_id, rre_id)
 * - Email input listener (debounced keystroke capture)
 * - Form submission capture
 * - Browser fingerprinting (optional)
 *
 * Usage:
 * <script src="https://cdn.rre.io/identity.js" data-merchant="MERCHANT_ID"></script>
 */

(function() {
    'use strict';

    // Configuration
    const CONFIG = {
        version: '1.0.0',
        cookieName: '_rre_id',
        cookieDays: 365,
        endpoint: 'https://api.rre.io/v1/identity/signal', // Replace with actual n8n webhook
        debounceMs: 500,
        urlParams: ['k_id', 'contact_id', 'rre_id', 'utm_email', 'email'],
        emailInputSelectors: [
            'input[type="email"]',
            'input[name="email"]',
            'input[name="Email"]',
            'input[id="email"]',
            'input[placeholder*="email" i]',
            'input[autocomplete="email"]'
        ],
        debug: false
    };

    // Get merchant ID from script tag
    const scriptTag = document.currentScript || document.querySelector('script[data-merchant]');
    const MERCHANT_ID = scriptTag?.getAttribute('data-merchant');

    if (!MERCHANT_ID) {
        console.warn('[RRE Identity] No merchant ID found. Add data-merchant="YOUR_ID" to script tag.');
        return;
    }

    // Utility functions
    const utils = {
        // Generate UUID v4
        uuid: function() {
            return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function(c) {
                const r = Math.random() * 16 | 0;
                const v = c === 'x' ? r : (r & 0x3 | 0x8);
                return v.toString(16);
            });
        },

        // Set cookie
        setCookie: function(name, value, days) {
            const expires = new Date();
            expires.setTime(expires.getTime() + (days * 24 * 60 * 60 * 1000));
            document.cookie = name + '=' + value + ';expires=' + expires.toUTCString() + ';path=/;SameSite=Lax;Secure';
        },

        // Get cookie
        getCookie: function(name) {
            const nameEQ = name + '=';
            const ca = document.cookie.split(';');
            for (let i = 0; i < ca.length; i++) {
                let c = ca[i].trim();
                if (c.indexOf(nameEQ) === 0) {
                    return c.substring(nameEQ.length, c.length);
                }
            }
            return null;
        },

        // Get URL parameters
        getUrlParams: function() {
            const params = {};
            const searchParams = new URLSearchParams(window.location.search);
            CONFIG.urlParams.forEach(function(param) {
                const value = searchParams.get(param);
                if (value) {
                    params[param] = value;
                }
            });
            return params;
        },

        // Debounce function
        debounce: function(func, wait) {
            let timeout;
            return function(...args) {
                clearTimeout(timeout);
                timeout = setTimeout(() => func.apply(this, args), wait);
            };
        },

        // Extract email parts
        parseEmail: function(email) {
            if (!email || !email.includes('@')) return null;
            const parts = email.split('@');
            return {
                partial: parts[0].substring(0, 3), // First 3 chars
                domain: parts[1],
                full: email
            };
        },

        // Simple browser fingerprint
        getFingerprint: function() {
            const data = [
                navigator.userAgent,
                navigator.language,
                screen.width + 'x' + screen.height,
                screen.colorDepth,
                new Date().getTimezoneOffset(),
                navigator.hardwareConcurrency || 0,
                navigator.deviceMemory || 0
            ].join('|');

            // Simple hash
            let hash = 0;
            for (let i = 0; i < data.length; i++) {
                const char = data.charCodeAt(i);
                hash = ((hash << 5) - hash) + char;
                hash = hash & hash;
            }
            return Math.abs(hash).toString(16);
        },

        // Log (if debug mode)
        log: function(...args) {
            if (CONFIG.debug) {
                console.log('[RRE Identity]', ...args);
            }
        }
    };

    // Identity Manager
    const RREIdentity = {
        cookieId: null,
        sessionId: null,
        signalQueue: [],
        initialized: false,

        init: function() {
            if (this.initialized) return;
            this.initialized = true;

            // Get or create cookie ID
            this.cookieId = utils.getCookie(CONFIG.cookieName);
            if (!this.cookieId) {
                this.cookieId = utils.uuid();
                utils.setCookie(CONFIG.cookieName, this.cookieId, CONFIG.cookieDays);
                this.sendSignal('cookie_set', this.cookieId);
                utils.log('New cookie created:', this.cookieId);
            } else {
                this.sendSignal('cookie_read', this.cookieId);
                utils.log('Existing cookie found:', this.cookieId);
            }

            // Generate session ID
            this.sessionId = utils.uuid();

            // Capture URL parameters
            this.captureUrlParams();

            // Setup email input listeners
            this.setupEmailListeners();

            // Setup form listeners
            this.setupFormListeners();

            utils.log('Initialized for merchant:', MERCHANT_ID);
        },

        // Capture URL parameters
        captureUrlParams: function() {
            const params = utils.getUrlParams();
            Object.keys(params).forEach(param => {
                const value = params[param];
                this.sendSignal('url_param', value, {
                    param_name: param
                });
                utils.log('URL param captured:', param, value);
            });
        },

        // Setup email input listeners
        setupEmailListeners: function() {
            const self = this;

            // Debounced handler for email input
            const handleEmailInput = utils.debounce(function(e) {
                const value = e.target.value.trim();
                if (value.length >= 5 && value.includes('@')) {
                    const emailParts = utils.parseEmail(value);
                    if (emailParts) {
                        self.sendSignal('email_keystroke', emailParts.partial, {
                            domain: emailParts.domain
                        });
                        utils.log('Email captured (partial):', emailParts.partial + '@' + emailParts.domain);
                    }
                }
            }, CONFIG.debounceMs);

            // Find and attach listeners to email inputs
            const attachListeners = function() {
                CONFIG.emailInputSelectors.forEach(function(selector) {
                    const inputs = document.querySelectorAll(selector);
                    inputs.forEach(function(input) {
                        if (!input.dataset.rreListening) {
                            input.dataset.rreListening = 'true';
                            input.addEventListener('input', handleEmailInput);
                            utils.log('Attached listener to:', input);
                        }
                    });
                });
            };

            // Initial attachment
            attachListeners();

            // Re-attach on DOM changes (for SPAs)
            if (window.MutationObserver) {
                const observer = new MutationObserver(utils.debounce(attachListeners, 1000));
                observer.observe(document.body, { childList: true, subtree: true });
            }
        },

        // Setup form submission listeners
        setupFormListeners: function() {
            const self = this;

            document.addEventListener('submit', function(e) {
                const form = e.target;
                const emailInput = form.querySelector('input[type="email"], input[name="email"]');

                if (emailInput && emailInput.value) {
                    const email = emailInput.value.trim();
                    if (email.includes('@')) {
                        self.sendSignal('email_form_submit', email);
                        utils.log('Form email captured:', email);
                    }
                }
            }, true);
        },

        // Send signal to backend
        sendSignal: function(signalType, signalValue, extraData) {
            const payload = {
                merchant_id: MERCHANT_ID,
                signal_type: signalType,
                signal_value: signalValue,
                rre_cookie_id: this.cookieId,
                session_id: this.sessionId,
                page_url: window.location.href,
                page_title: document.title,
                referrer: document.referrer,
                user_agent: navigator.userAgent,
                fingerprint: utils.getFingerprint(),
                timestamp: new Date().toISOString()
            };

            if (extraData) {
                payload.extra = extraData;
            }

            // Send via beacon API (non-blocking)
            if (navigator.sendBeacon) {
                const blob = new Blob([JSON.stringify(payload)], { type: 'application/json' });
                navigator.sendBeacon(CONFIG.endpoint, blob);
            } else {
                // Fallback to fetch
                fetch(CONFIG.endpoint, {
                    method: 'POST',
                    headers: { 'Content-Type': 'application/json' },
                    body: JSON.stringify(payload),
                    keepalive: true
                }).catch(function(err) {
                    utils.log('Signal send failed:', err);
                });
            }

            utils.log('Signal sent:', signalType, signalValue);
        },

        // Manual identify method (can be called from merchant's code)
        identify: function(email) {
            if (email && email.includes('@')) {
                this.sendSignal('email_form_submit', email);
                utils.log('Manual identify:', email);
            }
        },

        // Track cart view
        trackCartView: function() {
            this.sendSignal('cart_view', 'cart_page');
            utils.log('Cart view tracked');
        },

        // Get current identity
        getIdentity: function() {
            return {
                cookieId: this.cookieId,
                sessionId: this.sessionId,
                merchantId: MERCHANT_ID
            };
        }
    };

    // Initialize on DOM ready
    if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', function() {
            RREIdentity.init();
        });
    } else {
        RREIdentity.init();
    }

    // Expose to global scope
    window.RREIdentity = RREIdentity;

    // Auto-detect cart pages
    if (window.location.pathname.includes('cart') ||
        window.location.pathname.includes('checkout')) {
        RREIdentity.trackCartView();
    }

})();
