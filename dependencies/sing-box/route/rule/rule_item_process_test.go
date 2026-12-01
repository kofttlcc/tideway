package rule

import (
	"testing"

	"github.com/sagernet/sing-box/adapter"
)

func TestSurgeProcessNameThreeModes(t *testing.T) {
	chromeMain := &adapter.InboundContext{
		ProcessInfo: &adapter.ConnectionOwner{
			ProcessPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
		},
	}
	chromeHelper := &adapter.InboundContext{
		ProcessInfo: &adapter.ConnectionOwner{
			ProcessPath: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/120.0/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper",
		},
	}
	chromeCanary := &adapter.InboundContext{
		ProcessInfo: &adapter.ConnectionOwner{
			ProcessPath: "/Applications/Google Chrome Canary.app/Contents/MacOS/Google Chrome Canary",
		},
	}
	curlProc := &adapter.InboundContext{
		ProcessInfo: &adapter.ConnectionOwner{
			ProcessPath: "/usr/bin/curl",
		},
	}
	nilProcessInfo := &adapter.InboundContext{}
	emptyProcessPath := &adapter.InboundContext{
		ProcessInfo: &adapter.ConnectionOwner{ProcessPath: ""},
	}

	t.Run("Mode1_ExactFilename_via_process_name", func(t *testing.T) {
		item := NewProcessItem([]string{"Google Chrome"})
		if !item.Match(chromeMain) {
			t.Fatal("expected exact filename 'Google Chrome' to match Chrome main executable")
		}
		if item.Match(chromeHelper) {
			t.Fatal("exact filename 'Google Chrome' must not match 'Google Chrome Helper'")
		}
		if item.Match(nilProcessInfo) || item.Match(emptyProcessPath) {
			t.Fatal("nil or empty ProcessInfo must not match")
		}
		caseMismatch := NewProcessItem([]string{"google chrome"})
		if caseMismatch.Match(chromeMain) {
			t.Fatal("process_name match is case-sensitive and must not match wrong case")
		}
	})

	t.Run("Mode1b_WildcardFilename_via_process_path_regex", func(t *testing.T) {
		// Surge PROCESS-NAME,Google Chrome* -> (^|/)Google Chrome[^/]*$
		starItem, err := NewProcessPathRegexItem([]string{`(^|/)Google Chrome[^/]*$`})
		if err != nil {
			t.Fatalf("compile regex: %v", err)
		}
		if !starItem.Match(chromeMain) {
			t.Fatal("expected wildcard filename regex to match Google Chrome")
		}
		if !starItem.Match(chromeHelper) {
			t.Fatal("expected wildcard filename regex to match Google Chrome Helper")
		}
		if starItem.Match(curlProc) {
			t.Fatal("expected wildcard filename regex not to match curl")
		}

		// Surge PROCESS-NAME,c?rl -> (^|/)c[^/]rl$
		qItem, err := NewProcessPathRegexItem([]string{`(^|/)c[^/]rl$`})
		if err != nil {
			t.Fatalf("compile regex: %v", err)
		}
		if !qItem.Match(curlProc) {
			t.Fatal("expected single-char wildcard regex to match /usr/bin/curl")
		}
		if qItem.Match(chromeMain) {
			t.Fatal("expected c?rl not to match Google Chrome")
		}
	})

	t.Run("Mode2_FullPath_via_process_path", func(t *testing.T) {
		item := NewProcessPathItem([]string{"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"})
		if !item.Match(chromeMain) {
			t.Fatal("expected exact full path to match Chrome main binary")
		}
		if item.Match(chromeHelper) {
			t.Fatal("exact full path must not match Chrome helper binary")
		}
		if item.Match(nilProcessInfo) || item.Match(emptyProcessPath) {
			t.Fatal("nil or empty ProcessInfo must not match")
		}
	})

	t.Run("Mode3_AppBundlePrefix_via_process_path_regex", func(t *testing.T) {
		// Surge PROCESS-NAME,/Applications/Google Chrome.app/ -> ^/Applications/Google Chrome\.app/
		item, err := NewProcessPathRegexItem([]string{`^/Applications/Google Chrome\.app/`})
		if err != nil {
			t.Fatalf("compile regex: %v", err)
		}
		if !item.Match(chromeMain) {
			t.Fatal("expected bundle prefix regex to match Chrome main binary")
		}
		if !item.Match(chromeHelper) {
			t.Fatal("expected bundle prefix regex to match nested Chrome helper binary")
		}
		if item.Match(chromeCanary) {
			t.Fatal("expected Chrome bundle prefix not to match Chrome Canary")
		}
		if item.Match(nilProcessInfo) || item.Match(emptyProcessPath) {
			t.Fatal("nil or empty ProcessInfo must not match")
		}
	})
}
