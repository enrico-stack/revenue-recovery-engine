# Credential IDs to Update

After importing the workflows, you need to update the credential ID references. Search for these placeholder values and replace them with your actual credential IDs.

## Placeholder Values to Replace

| Placeholder | Credential Type | Used In |
|-------------|-----------------|---------|
| `SUPABASE_CREDENTIALS_ID` | PostgreSQL | All workflows |
| `N8N_INTERNAL_AUTH_ID` | HTTP Header Auth | Orchestrator, Triggers, Sequences |
| `RESEND_API_KEY_ID` | HTTP Header Auth | RRE-30-Channel-Email |
| `SHOPIFY_CREDENTIALS_ID` | Shopify API | RRE-01-Shopify-Cart-Trigger |
| `WOOCOMMERCE_CREDENTIALS_ID` | WooCommerce API | RRE-02-WooCommerce-Cart-Trigger |

## How to Find Your Credential IDs

1. Go to n8n Settings > Credentials
2. Click on each credential
3. Look at the URL - the ID is the last part: `/credentials/{id}`

## Quick Find & Replace

In each workflow JSON file, search and replace:

```
"SUPABASE_CREDENTIALS_ID" → "your-actual-postgres-credential-id"
"N8N_INTERNAL_AUTH_ID" → "your-actual-auth-credential-id"
"RESEND_API_KEY_ID" → "your-actual-resend-credential-id"
"SHOPIFY_CREDENTIALS_ID" → "your-actual-shopify-credential-id"
"WOOCOMMERCE_CREDENTIALS_ID" → "your-actual-woocommerce-credential-id"
```

## Or Update via n8n UI

1. Import the workflow
2. Open each node that shows a credential error
3. Select the correct credential from the dropdown
4. Save the workflow
