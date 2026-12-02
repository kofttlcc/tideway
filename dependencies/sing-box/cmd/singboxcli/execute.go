package singboxcli

import (
	"os"

	"github.com/spf13/cobra"
)

// Execute dispatches a sing-box CLI invocation using the provided arguments
// (excluding argv[0]), resetting package-level persistent flag state and
// Cobra's root command args so repeated calls in unit tests remain isolated.
func Execute(args []string) error {
	configPaths = nil
	configDirectories = nil
	workingDir = ""
	disableColor = false
	mainCommand.SetArgs(args)
	return mainCommand.Execute()
}

// ExecuteOSArgs executes sing-box CLI using os.Args[1:].
func ExecuteOSArgs() error {
	return Execute(os.Args[1:])
}

// RootCommand returns the Cobra root command for build-time helpers such as
// shell completion generation.
func RootCommand() *cobra.Command {
	return mainCommand
}
