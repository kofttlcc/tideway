package platform

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"

	C "github.com/sagernet/sing-box/constant"
)

// CoreCommit, BuildRevision, BuildTimestamp, and SourceKind can be overridden at
// link time via -ldflags "-X local.tideway/nativeworker/internal/platform.<Var>=...".
var (
	CoreCommit     = ""
	BuildRevision  = ""
	BuildTimestamp = ""
	SourceKind     = "local-vendor"
)

type SourceMetadata struct {
	CoreVersion    string `json:"coreVersion"`
	CoreCommit     string `json:"coreCommit,omitempty"`
	BuildRevision  string `json:"buildRevision,omitempty"`
	BuildTimestamp string `json:"buildTimestamp,omitempty"`
	SourceKind     string `json:"sourceKind"`
}

func BuildMetadata() SourceMetadata {
	return SourceMetadata{
		CoreVersion:    C.Version,
		CoreCommit:     CoreCommit,
		BuildRevision:  BuildRevision,
		BuildTimestamp: BuildTimestamp,
		SourceKind:     SourceKind,
	}
}

func BuildMetadataDigest() string {
	raw, _ := json.Marshal(BuildMetadata())
	h := sha256.Sum256(raw)
	return hex.EncodeToString(h[:])
}
