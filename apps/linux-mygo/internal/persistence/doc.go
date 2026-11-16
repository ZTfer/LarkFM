// Package persistence owns SQLite schema, migrations and repository
// implementations. UI and core must not import database/sql drivers
// from this package's callers except through app assembly.
package persistence
