-- Schema D1 (SQLite serverless) do DaoStream Gateway
-- Aplicar com:
--   npx wrangler d1 execute daostream-gateway-db --remote --file=./schema.sql

CREATE TABLE IF NOT EXISTS entitlements (
  pubkey_hex TEXT PRIMARY KEY NOT NULL,
  tier TEXT NOT NULL DEFAULT 'free',          -- 'free' | 'plus' | 'pro'
  ads_enabled INTEGER NOT NULL DEFAULT 1,     -- 1 = exibe anúncios, 0 = sem anúncios
  expires_at TEXT,                            -- ISO-8601 UTC (NULL = sem expiração / vitalício)
  source TEXT NOT NULL DEFAULT 'manual',      -- 'pix' | 'stripe' | 'lightning' | 'play_billing' | 'manual'
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS native_ads (
  id TEXT PRIMARY KEY NOT NULL,
  placement TEXT NOT NULL,                    -- 'feed_inline' | 'reader_chapter_end' | 'catalog_banner'
  title TEXT NOT NULL,
  subtitle TEXT NOT NULL DEFAULT '',
  cta_label TEXT NOT NULL DEFAULT 'Saiba mais',
  target_url TEXT NOT NULL,
  image_url TEXT,
  sponsor_name TEXT NOT NULL DEFAULT 'Parceiro',
  badge_text TEXT NOT NULL DEFAULT 'Patrocinado',
  work_tag TEXT,                              -- opcional: segmentação por slug/gênero da obra
  priority INTEGER NOT NULL DEFAULT 0,
  active INTEGER NOT NULL DEFAULT 1,
  created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_native_ads_placement_active
  ON native_ads (placement, active, priority DESC);

CREATE TABLE IF NOT EXISTS payment_events (
  event_id TEXT PRIMARY KEY NOT NULL,
  pubkey_hex TEXT NOT NULL,
  provider TEXT NOT NULL,
  tier TEXT NOT NULL,
  amount_cents INTEGER NOT NULL DEFAULT 0,
  currency TEXT NOT NULL DEFAULT 'BRL',
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS ad_metrics_daily (
  ad_id TEXT NOT NULL,
  metric_date TEXT NOT NULL,                  -- YYYY-MM-DD (UTC)
  placement TEXT NOT NULL,
  impressions INTEGER NOT NULL DEFAULT 0,
  clicks INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (ad_id, metric_date, placement)
);

CREATE INDEX IF NOT EXISTS idx_ad_metrics_date
  ON ad_metrics_daily (metric_date DESC);

CREATE TABLE IF NOT EXISTS gateway_settings (
  key TEXT PRIMARY KEY NOT NULL,
  value TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
