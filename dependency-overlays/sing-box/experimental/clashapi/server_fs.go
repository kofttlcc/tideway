package clashapi

import (
	"context"
	"net/http"

	"github.com/sagernet/sing-box/internal/managedfile"
)

type Dir http.Dir

func (d Dir) Open(name string) (http.File, error) {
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

// Production context path; the original Dir remains unchanged.
type managedDir struct {
	ctx context.Context
	root string
}

func (d managedDir) Open(name string) (http.File, error) {
	file, err := managedfile.FileSystem(d.ctx, d.root, Dir(d.root)).Open(name)
	if err != nil { return nil, err }
	return &fileWrapper{file}, nil
}
