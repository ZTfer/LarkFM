#!/usr/bin/env swift
// Prints a small synthetic-library baseline. Prefer package tests for CI;
// use this helper for local 10×100 / larger spot checks from Xcode playgrounds
// or by adapting into a package executable later.
//
// Automated gate: `swift test --package-path apps/apple/Packages/LarkFMInfrastructure --filter syntheticLibrarySmallBaselineRuns`
print("Use SyntheticLibrarySeeder.measureSmallBaseline via package tests.")
print("Target full matrix 100 feeds × 1000 episodes is manual / long-running; record numbers in docs/superpowers/records.")
