// The simple SCANQRC backend: gozxing behind the C ABI in backend/README.md.
//
//	go build -buildmode=c-shared -o libsimple.SUFFIX .
package main

/*
#include <stdint.h>
#include <stdlib.h>
*/
import "C"

import (
	"encoding/json"
	"errors"
	"fmt"
	"sync/atomic"
	"unsafe"

	"github.com/makiuchi-d/gozxing"
	multiqr "github.com/makiuchi-d/gozxing/multi/qrcode"
)

func main() {}

var ready atomic.Bool

// JSON envelope matches scanqr_c / BoofCV (ok, error, messages, failures).
type envelope struct {
	OK       bool     `json:"ok"`
	Error    *string  `json:"error"`
	Messages []string `json:"messages"`
	Failures []string `json:"failures"`
}

func okEnvelope(messages, failures []string) envelope {
	if messages == nil {
		messages = []string{}
	}
	if failures == nil {
		failures = []string{}
	}
	return envelope{OK: true, Messages: messages, Failures: failures}
}

func fatalEnvelope(msg string) envelope {
	return envelope{
		OK:       false,
		Error:    &msg,
		Messages: []string{},
		Failures: []string{},
	}
}

func marshalEnvelope(e envelope) string {
	b, err := json.Marshal(e)
	if err != nil {
		fallback := `{"ok":false,"error":"json marshal failed","messages":[],"failures":[]}`
		return fallback
	}
	return string(b)
}

func isNotFound(err error) bool {
	if err == nil {
		return false
	}
	if _, ok := err.(gozxing.NotFoundException); ok {
		return true
	}
	var nfe gozxing.NotFoundException
	return errors.As(err, &nfe)
}

func detectQR(gray []byte, width, height, stride int) envelope {
	if gray == nil {
		return fatalEnvelope("pixels is null")
	}
	if width <= 0 || height <= 0 {
		return fatalEnvelope("invalid dimensions")
	}
	if stride < width {
		return fatalEnvelope("stride smaller than width")
	}
	needed := (height-1)*stride + width
	if len(gray) < needed {
		return fatalEnvelope("buffer too small")
	}

	src, err := gozxing.NewPlanarYUVLuminanceSource(
		gray, stride, height, 0, 0, width, height, false,
	)
	if err != nil {
		return fatalEnvelope(err.Error())
	}

	results, err := decodeAll(src)
	if (err != nil || len(results) == 0) && src != nil {
		invResults, invErr := decodeAll(src.Invert())
		if invErr == nil && len(invResults) > 0 {
			results, err = invResults, nil
		} else if err != nil && invErr != nil {
			err = invErr
		}
	}

	if err != nil {
		if isNotFound(err) {
			return okEnvelope(nil, nil)
		}
		return okEnvelope(nil, []string{err.Error()})
	}

	messages := make([]string, 0, len(results))
	for _, r := range results {
		if r == nil {
			continue
		}
		messages = append(messages, r.GetText())
	}
	return okEnvelope(messages, nil)
}

func decodeAll(src gozxing.LuminanceSource) ([]*gozxing.Result, error) {
	bmp, err := gozxing.NewBinaryBitmap(gozxing.NewHybridBinarizer(src))
	if err != nil {
		return nil, err
	}
	hints := map[gozxing.DecodeHintType]interface{}{
		gozxing.DecodeHintType_TRY_HARDER: true,
	}
	return multiqr.NewQRCodeMultiReader().DecodeMultiple(bmp, hints)
}

func cString(s string) *C.char {
	return C.CString(s)
}

//export SCANQRC_simple_init
func SCANQRC_simple_init() C.int {
	ready.Store(true)
	return 0
}

//export SCANQRC_simple_qr_detect
func SCANQRC_simple_qr_detect(gray *C.uint8_t, width, height, stride C.int) (result *C.char) {
	defer func() {
		if r := recover(); r != nil {
			e := fatalEnvelope(fmt.Sprint(r))
			result = cString(marshalEnvelope(e))
		}
	}()

	if !ready.Load() {
		return nil
	}
	if gray == nil {
		return cString(marshalEnvelope(fatalEnvelope("pixels is null")))
	}

	w, h, s := int(width), int(height), int(stride)
	if w <= 0 || h <= 0 || s < w {
		var msg string
		switch {
		case w <= 0 || h <= 0:
			msg = "invalid dimensions"
		default:
			msg = "stride smaller than width"
		}
		return cString(marshalEnvelope(fatalEnvelope(msg)))
	}

	n := h * s
	buf := C.GoBytes(unsafe.Pointer(gray), C.int(n))
	return cString(marshalEnvelope(detectQR(buf, w, h, s)))
}

//export SCANQRC_simple_qr_free
func SCANQRC_simple_qr_free(json *C.char) {
	if json != nil {
		C.free(unsafe.Pointer(json))
	}
}

//export SCANQRC_simple_shutdown
func SCANQRC_simple_shutdown() {
	ready.Store(false)
}
