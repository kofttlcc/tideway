package aether

import (
	"bytes"
	"errors"
	"fmt"
	"math"
	"reflect"
	"strings"
	"testing"
	"time"
)

type testRequire struct{}

var require testRequire

func formatMsgSlice(parts []any) string {
	if len(parts) == 0 {
		return ""
	}
	if format, ok := parts[0].(string); ok && len(parts) > 1 {
		return ": " + fmt.Sprintf(format, parts[1:]...)
	}
	return ": " + fmt.Sprint(parts...)
}

func (testRequire) formatMsg(msgAndArgs ...any) string {
	return formatMsgSlice(msgAndArgs)
}

func (r testRequire) NoError(t testing.TB, err error, msgAndArgs ...any) {
	t.Helper()
	if err != nil {
		t.Fatalf("expected no error, got %v%s", err, r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) Error(t testing.TB, err error, msgAndArgs ...any) {
	t.Helper()
	if err == nil {
		t.Fatalf("expected error, got nil%s", r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) ErrorIs(t testing.TB, err, target error, msgAndArgs ...any) {
	t.Helper()
	if !errors.Is(err, target) {
		t.Fatalf("expected error %v to match %v%s", err, target, r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) ErrorContains(t testing.TB, err error, substr string, msgAndArgs ...any) {
	t.Helper()
	if err == nil {
		t.Fatalf("expected error containing %q, got nil%s", substr, r.formatMsg(msgAndArgs...))
	}
	if !strings.Contains(err.Error(), substr) {
		t.Fatalf("expected error %q to contain %q%s", err.Error(), substr, r.formatMsg(msgAndArgs...))
	}
}

func objectsEqual(expected, actual any) bool {
	if expected == nil || actual == nil {
		return expected == actual
	}
	if expBytes, ok := expected.([]byte); ok {
		actBytes, ok2 := actual.([]byte)
		if !ok2 {
			return false
		}
		if expBytes == nil || actBytes == nil {
			return expBytes == nil && actBytes == nil
		}
		return bytes.Equal(expBytes, actBytes)
	}
	return reflect.DeepEqual(expected, actual)
}

func (r testRequire) Equal(t testing.TB, expected, actual any, msgAndArgs ...any) {
	t.Helper()
	if !objectsEqual(expected, actual) {
		t.Fatalf("expected %#v, got %#v%s", expected, actual, r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) NotEqual(t testing.TB, expected, actual any, msgAndArgs ...any) {
	t.Helper()
	if objectsEqual(expected, actual) {
		t.Fatalf("expected values not to equal %#v%s", actual, r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) Same(t testing.TB, expected, actual any, msgAndArgs ...any) {
	t.Helper()
	if expected != actual {
		t.Fatalf("expected same pointer/identity %p (%#v), got %p (%#v)%s", expected, expected, actual, actual, r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) True(t testing.TB, value bool, msgAndArgs ...any) {
	t.Helper()
	if !value {
		t.Fatalf("expected true, got false%s", r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) False(t testing.TB, value bool, msgAndArgs ...any) {
	t.Helper()
	if value {
		t.Fatalf("expected false, got true%s", r.formatMsg(msgAndArgs...))
	}
}

func isNilValue(object any) bool {
	if object == nil {
		return true
	}
	v := reflect.ValueOf(object)
	switch v.Kind() {
	case reflect.Chan, reflect.Func, reflect.Interface, reflect.Map, reflect.Ptr, reflect.Slice:
		return v.IsNil()
	default:
		return false
	}
}

func (r testRequire) Nil(t testing.TB, object any, msgAndArgs ...any) {
	t.Helper()
	if !isNilValue(object) {
		t.Fatalf("expected nil, got %#v%s", object, r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) NotNil(t testing.TB, object any, msgAndArgs ...any) {
	t.Helper()
	if isNilValue(object) {
		t.Fatalf("expected non-nil value%s", r.formatMsg(msgAndArgs...))
	}
}

func isEmptyValue(object any) bool {
	if object == nil {
		return true
	}
	v := reflect.ValueOf(object)
	switch v.Kind() {
	case reflect.Chan, reflect.Map, reflect.Slice, reflect.String, reflect.Array:
		return v.Len() == 0
	case reflect.Ptr:
		if v.IsNil() {
			return true
		}
		return isEmptyValue(v.Elem().Interface())
	default:
		return v.IsZero()
	}
}

func (r testRequire) Empty(t testing.TB, object any, msgAndArgs ...any) {
	t.Helper()
	if !isEmptyValue(object) {
		t.Fatalf("expected empty, got %#v%s", object, r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) NotEmpty(t testing.TB, object any, msgAndArgs ...any) {
	t.Helper()
	if isEmptyValue(object) {
		t.Fatalf("expected non-empty, got %#v%s", object, r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) Zero(t testing.TB, i any, msgAndArgs ...any) {
	t.Helper()
	if i != nil && !reflect.ValueOf(i).IsZero() {
		t.Fatalf("expected zero value, got %#v%s", i, r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) NotZero(t testing.TB, i any, msgAndArgs ...any) {
	t.Helper()
	if i == nil || reflect.ValueOf(i).IsZero() {
		t.Fatalf("expected non-zero value, got %#v%s", i, r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) Len(t testing.TB, object any, length int, msgAndArgs ...any) {
	t.Helper()
	v := reflect.ValueOf(object)
	if !v.IsValid() {
		t.Fatalf("expected length %d, got invalid value%s", length, r.formatMsg(msgAndArgs...))
	}
	if got := v.Len(); got != length {
		t.Fatalf("expected length %d, got %d%s", length, got, r.formatMsg(msgAndArgs...))
	}
}

func containsValue(container, item any) bool {
	if s, ok := container.(string); ok {
		sub, ok2 := item.(string)
		return ok2 && strings.Contains(s, sub)
	}
	if b, ok := container.([]byte); ok {
		if sub, ok2 := item.([]byte); ok2 {
			return bytes.Contains(b, sub)
		}
	}
	v := reflect.ValueOf(container)
	switch v.Kind() {
	case reflect.Map:
		return v.MapIndex(reflect.ValueOf(item)).IsValid()
	case reflect.Slice, reflect.Array:
		for i := 0; i < v.Len(); i++ {
			if objectsEqual(v.Index(i).Interface(), item) {
				return true
			}
		}
	}
	return false
}

func (r testRequire) Contains(t testing.TB, s, contains any, msgAndArgs ...any) {
	t.Helper()
	if !containsValue(s, contains) {
		t.Fatalf("expected %#v to contain %#v%s", s, contains, r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) NotContains(t testing.TB, s, contains any, msgAndArgs ...any) {
	t.Helper()
	if containsValue(s, contains) {
		t.Fatalf("expected %#v not to contain %#v%s", s, contains, r.formatMsg(msgAndArgs...))
	}
}

func compareValues(e1, e2 any) (int, bool) {
	if t1, ok := e1.(time.Time); ok {
		if t2, ok2 := e2.(time.Time); ok2 {
			return t1.Compare(t2), true
		}
	}
	v1 := reflect.ValueOf(e1)
	v2 := reflect.ValueOf(e2)
	if !v1.IsValid() || !v2.IsValid() {
		return 0, false
	}
	if v1.Kind() == reflect.String && v2.Kind() == reflect.String {
		return strings.Compare(v1.String(), v2.String()), true
	}
	switch {
	case v1.CanInt() && v2.CanInt():
		a, b := v1.Int(), v2.Int()
		if a < b {
			return -1, true
		}
		if a > b {
			return 1, true
		}
		return 0, true
	case v1.CanUint() && v2.CanUint():
		a, b := v1.Uint(), v2.Uint()
		if a < b {
			return -1, true
		}
		if a > b {
			return 1, true
		}
		return 0, true
	case (v1.CanFloat() || v1.CanInt() || v1.CanUint()) && (v2.CanFloat() || v2.CanInt() || v2.CanUint()):
		a, ok1 := toFloat64(v1)
		b, ok2 := toFloat64(v2)
		if !ok1 || !ok2 {
			return 0, false
		}
		if a < b {
			return -1, true
		}
		if a > b {
			return 1, true
		}
		return 0, true
	}
	return 0, false
}

func toFloat64(v reflect.Value) (float64, bool) {
	switch {
	case v.CanFloat():
		return v.Float(), true
	case v.CanInt():
		return float64(v.Int()), true
	case v.CanUint():
		return float64(v.Uint()), true
	default:
		return 0, false
	}
}

func (r testRequire) Greater(t testing.TB, e1, e2 any, msgAndArgs ...any) {
	t.Helper()
	cmp, ok := compareValues(e1, e2)
	if !ok || cmp <= 0 {
		t.Fatalf("expected %#v > %#v%s", e1, e2, r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) GreaterOrEqual(t testing.TB, e1, e2 any, msgAndArgs ...any) {
	t.Helper()
	cmp, ok := compareValues(e1, e2)
	if !ok || cmp < 0 {
		t.Fatalf("expected %#v >= %#v%s", e1, e2, r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) Less(t testing.TB, e1, e2 any, msgAndArgs ...any) {
	t.Helper()
	cmp, ok := compareValues(e1, e2)
	if !ok || cmp >= 0 {
		t.Fatalf("expected %#v < %#v%s", e1, e2, r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) LessOrEqual(t testing.TB, e1, e2 any, msgAndArgs ...any) {
	t.Helper()
	cmp, ok := compareValues(e1, e2)
	if !ok || cmp > 0 {
		t.Fatalf("expected %#v <= %#v%s", e1, e2, r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) InDelta(t testing.TB, expected, actual any, delta float64, msgAndArgs ...any) {
	t.Helper()
	a, ok1 := toFloat64(reflect.ValueOf(expected))
	b, ok2 := toFloat64(reflect.ValueOf(actual))
	if !ok1 || !ok2 {
		t.Fatalf("non-numeric values in InDelta: %#v, %#v%s", expected, actual, r.formatMsg(msgAndArgs...))
	}
	diff := math.Abs(a - b)
	if math.IsNaN(diff) || diff > delta {
		t.Fatalf("expected %v and %v to be within %v (diff=%v)%s", expected, actual, delta, diff, r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) WithinDuration(t testing.TB, expected, actual time.Time, delta time.Duration, msgAndArgs ...any) {
	t.Helper()
	diff := expected.Sub(actual)
	if diff < 0 {
		diff = -diff
	}
	if diff > delta {
		t.Fatalf("expected %v and %v to be within %v (diff=%v)%s", expected, actual, delta, diff, r.formatMsg(msgAndArgs...))
	}
}

func (r testRequire) Eventually(t testing.TB, condition func() bool, waitFor, tick time.Duration, msgAndArgs ...any) {
	t.Helper()
	if condition() {
		return
	}
	if tick <= 0 {
		tick = 10 * time.Millisecond
	}
	deadline := time.NewTimer(waitFor)
	defer deadline.Stop()
	ticker := time.NewTicker(tick)
	defer ticker.Stop()
	for {
		select {
		case <-deadline.C:
			if condition() {
				return
			}
			t.Fatalf("condition never satisfied within %v%s", waitFor, r.formatMsg(msgAndArgs...))
		case <-ticker.C:
			if condition() {
				return
			}
		}
	}
}
