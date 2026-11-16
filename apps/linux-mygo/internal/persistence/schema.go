package persistence

// SchemaVersion is the latest applied migration version.
const SchemaVersion = 3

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

const schemaV2 = `
CREATE TABLE IF NOT EXISTS episodes (
	composite_key TEXT PRIMARY KEY NOT NULL,
	feed_key TEXT NOT NULL REFERENCES feeds(feed_key) ON DELETE CASCADE,
	episode_key TEXT NOT NULL,
	identity_source TEXT NOT NULL,
	title TEXT NOT NULL,
	guid TEXT,
	link TEXT,
	enclosure_url TEXT,
	pub_date TEXT,
	duration_ms INTEGER,
	summary TEXT,
	author TEXT
);

CREATE INDEX IF NOT EXISTS idx_episodes_feed
	ON episodes(feed_key);
`

const schemaV3 = `
CREATE TABLE IF NOT EXISTS episode_states (
	composite_key TEXT PRIMARY KEY NOT NULL,
	feed_key TEXT NOT NULL,
	episode_key TEXT NOT NULL,
	identity_source TEXT NOT NULL,
	position_ms INTEGER NOT NULL,
	duration_ms INTEGER,
	is_completed INTEGER NOT NULL DEFAULT 0,
	last_played_at TEXT NOT NULL,
	title TEXT NOT NULL DEFAULT '',
	enclosure_url TEXT
);

CREATE INDEX IF NOT EXISTS idx_episode_states_last_played
	ON episode_states(last_played_at DESC);
`
