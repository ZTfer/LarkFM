package i18n

import "testing"

func TestTFallsBackAndSwitches(t *testing.T) {
	SetForTests(LangEN)
	if T("nav.library") != "Library" {
		t.Fatalf("en %q", T("nav.library"))
	}
	SetForTests(LangZH)
	if T("nav.library") != "资料库" {
		t.Fatalf("zh %q", T("nav.library"))
	}
	if T("missing.key") != "missing.key" {
		t.Fatalf("missing %q", T("missing.key"))
	}
}
