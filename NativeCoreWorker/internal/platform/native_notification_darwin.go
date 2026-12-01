//go:build darwin && cgo

package platform

/*
#cgo LDFLAGS: -framework UserNotifications
#include "native_darwin.h"
#include <stdlib.h>
#include <errno.h>
*/
import "C"
import (
	"context"
	"encoding/json"
	"fmt"
	"github.com/sagernet/sing-box/adapter"
	"unsafe"
)

func notificationResult(code C.int) error {
	if code == 0 {
		return nil
	}
	if code == C.EBUSY || code == C.EAGAIN {
		return fmt.Errorf("%w:notificationCompletionOrReadback:%d", ErrProducerCleanupUnknown, int(code))
	}
	return fmt.Errorf("nativeNotificationRefused:%d", int(code))
}
func nativeNotificationSubmit(ctx context.Context, n *adapter.Notification) error {
	if e := ctx.Err(); e != nil {
		return e
	}
	b, e := json.Marshal(n)
	if e != nil {
		return e
	}
	value := C.CString(string(b))
	defer C.free(unsafe.Pointer(value))
	e = notificationResult(C.xp3_notification_submit(value))
	if ctx.Err() != nil {
		return fmt.Errorf("%w:notificationSubmissionContextEnded", ErrProducerCleanupUnknown)
	}
	return e
}
func nativeNotificationCancel(ctx context.Context, id string) error {
	if e := ctx.Err(); e != nil {
		return e
	}
	value := C.CString(id)
	defer C.free(unsafe.Pointer(value))
	e := notificationResult(C.xp3_notification_cancel(value))
	if ctx.Err() != nil {
		return fmt.Errorf("%w:notificationReadbackContextEnded", ErrProducerCleanupUnknown)
	}
	return e
}
