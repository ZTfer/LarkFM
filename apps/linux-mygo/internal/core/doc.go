// Package core holds domain values, use cases and capability interfaces.
// It must not import MyGo UI, SQLite drivers, HTTP clients or other
// infrastructure SDKs — those live under sibling internal packages and
// are injected through interfaces defined here.
//
// L1+ will add FeedKey/EpisodeKey alignment with packages/contracts
// native-v1. L0 keeps this package as a boundary marker only.
package core
