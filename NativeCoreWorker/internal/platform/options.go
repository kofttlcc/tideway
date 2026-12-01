package platform

import (
	"encoding/json"
	"errors"
	"reflect"
 "net"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common/logger"
)

// The producer receives the SAME full native Options pointer. There is no
// gomobile getter whitelist or reconstructed subset. Hooks remain process-local.
type InterfaceRequest struct {
	Options  *tun.Options
	Platform option.TunPlatformOptions
}
type InitRequest struct{ Manager adapter.NetworkManager }
type DefaultMonitorRequest struct{ Logger logger.Logger }
type CancelNotificationRequest struct {
	Identifier string
	TypeID     int32
}
type ShellRequest struct {
	User    *adapter.PlatformUser
	Command string
	Env     []string
	Term    string
	Rows    int32
	Cols    int32
}
type FieldSnapshot struct {
	Name     string          `json:"name"`
	Type     string          `json:"type"`
	Presence string          `json:"presence"`
	Value    json.RawMessage `json:"value,omitempty"`
	Handle   string          `json:"handle,omitempty"`
}

// Audit projection only. It cannot construct native options or grant resource
// authority. Integer FDs and Go hooks are represented as process-local handles.
func SnapshotOptions(o *tun.Options) ([]FieldSnapshot, error) {
	if o == nil {
		return nil, errors.New("nilNativeOptions")
	}
	rv := reflect.ValueOf(o).Elem()
	rt := rv.Type()
	r := make([]FieldSnapshot, 0, rt.NumField())
	for i := 0; i < rt.NumField(); i++ {
		f := rt.Field(i)
		v := rv.Field(i)
		x := FieldSnapshot{Name: f.Name, Type: f.Type.String(), Presence: "value"}
		switch f.Name {
		case "InterfaceFinder", "InterfaceMonitor", "Logger":
			if v.IsNil() {
				x.Presence = "nil"
			} else {
				x.Handle = "process-local:" + f.Name
			}
		case "FileDescriptor":
			x.Handle = "process-local-fd:requires-ledger-receipt"
		case "_TXChecksumOffload":
			b, _ := json.Marshal(v.Bool())
			x.Value = b
		default:
			if v.Kind() == reflect.Slice && v.IsNil() {
				x.Presence = "nil"
			}
			b, e := json.Marshal(v.Interface())
			if e != nil {
				return nil, e
			}
			x.Value = b
		}
		r = append(r, x)
	}
	return r, nil
}

// Original objects are process-local only; no FD, monitor or full native
// options are reconstructed from the broker wire projection.
type listenerProxyRequest struct {
 gate *Gate
 tag string
 kind string
 options option.ListenOptions
 listener net.Listener
 monitor tun.DefaultInterfaceMonitor
 socks bool
}
