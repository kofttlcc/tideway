//go:build darwin && cgo

package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"os"
	"runtime/debug"

	"github.com/sagernet/sing-box/cmd/singboxcli"
	"github.com/sagernet/sing-box/common/srs"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/route/rule"
	singjson "github.com/sagernet/sing/common/json"
	"local.tideway/nativeworker/internal/platform"
	"local.tideway/nativeworker/internal/session"
	"local.tideway/nativeworker/internal/wire"
)

func configureWorkerMemoryPolicy() {
	if os.Getenv("GOGC") == "" {
		debug.SetGCPercent(30)
	}
	if os.Getenv("GOMEMLIMIT") == "" {
		debug.SetMemoryLimit(112 << 20)
	}
}

func extractCLIModeArgs(args []string) ([]string, bool) {
	if len(args) >= 2 && args[0] == "--mode" && args[1] == "cli" {
		return args[2:], true
	}
	if len(args) >= 1 && args[0] == "--mode=cli" {
		return args[1:], true
	}
	return nil, false
}

func main() {
	if cliArgs, ok := extractCLIModeArgs(os.Args[1:]); ok {
		if err := singboxcli.Execute(cliArgs); err != nil {
			fmt.Fprintf(os.Stderr, "%v\n", err)
			os.Exit(1)
		}
		return
	}
	if len(os.Args) == 2 && os.Args[1] == "version" {
		printVersion()
		return
	}

	fs := flag.NewFlagSet("NativeCoreWorker", flag.ContinueOnError)
	fs.SetOutput(os.Stderr)
	mode := fs.String("mode", "worker", "Execution mode: worker, check, compile-ruleset, or cli")
	channelFD := fs.Int("channel-fd", 3, "Inherited AF_UNIX control socket FD in worker mode")
	configPath := fs.String("config", "", "Configuration JSON file path (or '-' for stdin) in check mode")
	workingDir := fs.String("working-dir", "", "Optional sing-box working directory in check mode")
	inputPath := fs.String("input", "-", "Rule-set JSON input file path (or '-' for stdin) in compile-ruleset mode")
	outputPath := fs.String("output", "-", "Compiled .srs output file path (or '-' for stdout) in compile-ruleset mode")
	showVersion := fs.Bool("version", false, "Print version and build metadata as JSON")
	if err := fs.Parse(os.Args[1:]); err != nil {
		os.Exit(64)
	}
	if fs.NArg() != 0 {
		fmt.Fprintln(os.Stderr, "NativeCoreWorker: unexpected positional arguments")
		os.Exit(64)
	}
	if *showVersion {
		printVersion()
		return
	}

	switch *mode {
	case "worker":
		configureWorkerMemoryPolicy()
		if *configPath != "" || *workingDir != "" {
			fmt.Fprintln(os.Stderr, "--config and --working-dir are only valid with --mode check")
			os.Exit(64)
		}
		channel, err := wire.InheritedChannelFD(*channelFD)
		if err != nil {
			fmt.Fprintf(os.Stderr, "channel setup failed: %v\n", err)
			os.Exit(1)
		}
		if err := wire.Serve(channel); err != nil {
			fmt.Fprintf(os.Stderr, "worker failed: %v\n", err)
			os.Exit(1)
		}
	case "check":
		if *configPath == "" {
			fmt.Fprintln(os.Stderr, "--config is required with --mode check")
			os.Exit(64)
		}
		if err := runCheck(*configPath, *workingDir); err != nil {
			fmt.Fprintf(os.Stderr, "check failed: %v\n", err)
			os.Exit(1)
		}
	case "compile-ruleset":
		if err := runCompileRuleSet(*inputPath, *outputPath); err != nil {
			fmt.Fprintf(os.Stderr, "compile-ruleset failed: %v\n", err)
			os.Exit(1)
		}
	default:
		fmt.Fprintf(os.Stderr, "unsupported --mode %q (expected worker, check, compile-ruleset, or cli)\n", *mode)
		os.Exit(64)
	}
}

func printVersion() {
	out := struct {
		Worker         string                  `json:"worker"`
		CoreVersion    string                  `json:"coreVersion"`
		CoreCommit     string                  `json:"coreCommit"`
		SourceMetadata platform.SourceMetadata `json:"sourceMetadata"`
		MetadataDigest string                  `json:"sourceMetadataDigest"`
	}{
		Worker:         "NativeCoreWorker",
		CoreVersion:    C.Version,
		CoreCommit:     platform.CoreCommit,
		SourceMetadata: platform.BuildMetadata(),
		MetadataDigest: platform.BuildMetadataDigest(),
	}
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	if err := enc.Encode(out); err != nil {
		fmt.Fprintf(os.Stderr, "version output failed: %v\n", err)
		os.Exit(1)
	}
}

func runCheck(configPath, workingDir string) error {
	var (
		raw []byte
		err error
	)
	if configPath == "-" {
		raw, err = io.ReadAll(os.Stdin)
	} else {
		raw, err = os.ReadFile(configPath)
	}
	if err != nil {
		return err
	}
	engine := session.NewHeadless()
	digest, err := engine.Check(context.Background(), raw, workingDir)
	if err != nil {
		return err
	}
	out := struct {
		OK           bool   `json:"ok"`
		CoreVersion  string `json:"coreVersion"`
		SourceDigest string `json:"sourceDigest"`
	}{
		OK:           true,
		CoreVersion:  C.Version,
		SourceDigest: digest,
	}
	return json.NewEncoder(os.Stdout).Encode(out)
}

const maxCompileRuleSetBytes = 32 * 1024 * 1024

func runCompileRuleSet(inputPath, outputPath string) error {
	var reader io.Reader
	if inputPath == "" || inputPath == "-" {
		reader = os.Stdin
	} else {
		f, err := os.Open(inputPath)
		if err != nil {
			return err
		}
		defer f.Close()
		reader = f
	}
	raw, err := io.ReadAll(io.LimitReader(reader, maxCompileRuleSetBytes+1))
	if err != nil {
		return err
	}
	if len(raw) == 0 {
		return fmt.Errorf("empty rule-set input")
	}
	if len(raw) > maxCompileRuleSetBytes {
		return fmt.Errorf("rule-set input exceeds %d bytes limit", maxCompileRuleSetBytes)
	}
	plainRuleSet, err := singjson.UnmarshalExtended[option.PlainRuleSetCompat](raw)
	if err != nil {
		return err
	}
	version := downgradeRuleSetVersion(plainRuleSet.Version, plainRuleSet.Options)

	if outputPath == "" || outputPath == "-" {
		return srs.Write(os.Stdout, plainRuleSet.Options, version)
	}
	outputFile, err := os.Create(outputPath)
	if err != nil {
		return err
	}
	if err := srs.Write(outputFile, plainRuleSet.Options, version); err != nil {
		_ = outputFile.Close()
		_ = os.Remove(outputPath)
		return err
	}
	return outputFile.Close()
}

func downgradeRuleSetVersion(version uint8, options option.PlainRuleSet) uint8 {
	if version == C.RuleSetVersion5 && !rule.HasHeadlessRule(options.Rules, func(r option.DefaultHeadlessRule) bool {
		return len(r.PackageNameRegex) > 0
	}) {
		version = C.RuleSetVersion4
	}
	if version == C.RuleSetVersion4 && !rule.HasHeadlessRule(options.Rules, func(r option.DefaultHeadlessRule) bool {
		return r.NetworkInterfaceAddress != nil && r.NetworkInterfaceAddress.Size() > 0 ||
			len(r.DefaultInterfaceAddress) > 0
	}) {
		version = C.RuleSetVersion3
	}
	if version == C.RuleSetVersion3 && !rule.HasHeadlessRule(options.Rules, func(r option.DefaultHeadlessRule) bool {
		return len(r.NetworkType) > 0 || r.NetworkIsExpensive || r.NetworkIsConstrained
	}) {
		version = C.RuleSetVersion2
	}
	return version
}
