package persistence

// SchemaVersion is the latest applied migration version.
const SchemaVersion = 1

const schemaV1 = `
CREATE TABLE IF NOT EXISTS feeds (
	feed_key TEXT PRIMARY KEY NOT NULL,
	canonical_url TEXT NOT NULL UNIQUE,
	title TEXT NOT NULL,
	author TEXT,
	summary TEXT,
	artwork_url TEXT,
	updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS subscriptions (
	feed_key TEXT PRIMARY KEY NOT NULL
		REFERENCES feeds(feed_key) ON DELETE CASCADE,
	status TEXT NOT NULL,
	subscribed_at TEXT NOT NULL,
	last_refreshed_at TEXT,
	last_refresh_error TEXT,
	auto_download_enabled INTEGER NOT NULL DEFAULT 0,
	auto_download_limit INTEGER NOT NULL DEFAULT 1
);

CREATE INDEX IF NOT EXISTS idx_subscriptions_status
	ON subscriptions(status);
`
