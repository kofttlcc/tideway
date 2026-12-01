package api

import (
	"context"
	"net/http"

	"github.com/sagernet/sing-box/internal/managedfile"
)

type dashboardDir http.Dir

func (d dashboardDir) Open(name string) (http.File, error) {
	file, err := http.Dir(d).Open(name)
	if err != nil {
		return nil, err
	}
	return &fileWrapper{file}, nil
}

// workaround for #2345 #2596
type fileWrapper struct {
	http.File
}

// Production context path; the original dashboardDir remains unchanged.
type managedDashboardDir struct {
	ctx context.Context
	root string
}

func (d managedDashboardDir) Open(name string) (http.File, error) {
	file, err := managedfile.FileSystem(d.ctx, d.root, dashboardDir(d.root)).Open(name)
	if err != nil { return nil, err }
	return &fileWrapper{file}, nil
}
