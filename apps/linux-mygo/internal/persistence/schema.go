package persistence

// SchemaVersion is the latest applied migration version.
const SchemaVersion = 8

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

const schemaV4 = `
CREATE TABLE IF NOT EXISTS queue_entries (
	composite_key TEXT PRIMARY KEY NOT NULL,
	feed_key TEXT NOT NULL,
	episode_key TEXT NOT NULL,
	identity_source TEXT NOT NULL,
	title TEXT NOT NULL,
	enclosure_url TEXT,
	duration_ms INTEGER,
	sort_index INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_queue_sort ON queue_entries(sort_index);

CREATE TABLE IF NOT EXISTS favorites (
	composite_key TEXT PRIMARY KEY NOT NULL,
	feed_key TEXT NOT NULL,
	episode_key TEXT NOT NULL,
	identity_source TEXT NOT NULL,
	title TEXT NOT NULL,
	enclosure_url TEXT,
	duration_ms INTEGER,
	favorited_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_favorites_at ON favorites(favorited_at DESC);

CREATE TABLE IF NOT EXISTS listening_history (
	composite_key TEXT PRIMARY KEY NOT NULL,
	feed_key TEXT NOT NULL,
	episode_key TEXT NOT NULL,
	identity_source TEXT NOT NULL,
	title TEXT NOT NULL,
	enclosure_url TEXT,
	duration_ms INTEGER,
	last_listened_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_history_at ON listening_history(last_listened_at DESC);

CREATE TABLE IF NOT EXISTS app_settings (
	key TEXT PRIMARY KEY NOT NULL,
	value TEXT NOT NULL
);
`

const schemaV5 = `
CREATE TABLE IF NOT EXISTS download_jobs (
	composite_key TEXT PRIMARY KEY NOT NULL,
	feed_key TEXT NOT NULL,
	episode_key TEXT NOT NULL,
	title TEXT NOT NULL,
	enclosure_url TEXT NOT NULL,
	status TEXT NOT NULL,
	progress REAL NOT NULL DEFAULT 0,
	error_message TEXT,
	updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_download_jobs_status
	ON download_jobs(status);

CREATE INDEX IF NOT EXISTS idx_download_jobs_feed
	ON download_jobs(feed_key);

CREATE TABLE IF NOT EXISTS download_assets (
	composite_key TEXT PRIMARY KEY NOT NULL,
	feed_key TEXT NOT NULL,
	episode_key TEXT NOT NULL,
	title TEXT NOT NULL,
	enclosure_url TEXT NOT NULL,
	relative_path TEXT,
	byte_size INTEGER,
	is_valid INTEGER NOT NULL DEFAULT 0,
	updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_download_assets_feed
	ON download_assets(feed_key);

CREATE INDEX IF NOT EXISTS idx_download_assets_valid
	ON download_assets(is_valid);
`

const schemaV6 = `
CREATE TABLE IF NOT EXISTS cloud_podcast_map (
	feed_key TEXT PRIMARY KEY NOT NULL,
	cloud_podcast_id TEXT NOT NULL UNIQUE,
	feed_url TEXT,
	updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS cloud_episode_map (
	composite_key TEXT PRIMARY KEY NOT NULL,
	feed_key TEXT NOT NULL,
	episode_key TEXT NOT NULL,
	cloud_episode_id TEXT NOT NULL UNIQUE,
	cloud_podcast_id TEXT NOT NULL,
	updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_cloud_episode_feed
	ON cloud_episode_map(feed_key);

CREATE TABLE IF NOT EXISTS sync_tombstones (
	kind TEXT NOT NULL,
	cloud_id TEXT NOT NULL,
	user_id TEXT NOT NULL,
	created_at TEXT NOT NULL,
	PRIMARY KEY (kind, cloud_id, user_id)
);

CREATE TABLE IF NOT EXISTS sync_meta (
	user_id TEXT NOT NULL,
	key TEXT NOT NULL,
	value TEXT NOT NULL,
	PRIMARY KEY (user_id, key)
);
`

// Existing mappings need one full catalog pull to discover their conflict keys.
const schemaV7 = `
ALTER TABLE cloud_podcast_map ADD COLUMN itunes_id TEXT NOT NULL DEFAULT '';
DELETE FROM sync_meta WHERE key = 'last_sync_timestamp';
`

const schemaV8 = `
ALTER TABLE episodes ADD COLUMN content_updated_at TEXT;
ALTER TABLE queue_entries ADD COLUMN added_at TEXT;
ALTER TABLE listening_history ADD COLUMN is_deleted INTEGER NOT NULL DEFAULT 0;
`
