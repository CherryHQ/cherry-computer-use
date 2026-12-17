package webcdp

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// ErrStale indicates that the observed page cannot safely receive the gesture.
var ErrStale = errors.New("page or viewport changed since observation")

func singlePage(targets []Target, target Target) bool {
	count := 0
	for _, t := range targets {
		if t.Type != "page" {
			continue
		}
		if t != target {
			return false
		}
		count++
	}
	return count == 1 && target.ID != "" && target.URL != "" && target.Title != ""
}

func localSocket(raw string, port int, path string) bool {
	u, err := url.Parse(raw)
	return err == nil && u.Scheme == "ws" && u.Host == fmt.Sprintf("127.0.0.1:%d", port) && u.User == nil && (u.Path == path || (strings.HasSuffix(path, "/") && strings.HasPrefix(u.Path, path)))
}

// The port in a command line can be stale or belong to another browser.
func (e Endpoint) ownsBrowser(ctx context.Context) bool {
	req, err := http.NewRequestWithContext(ctx, "GET", fmt.Sprintf("http://127.0.0.1:%d/json/version", e.Port), nil)
	if err != nil {
		return false
	}
	client := http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	res, err := client.Do(req)
	if err != nil {
		return false
	}
	defer res.Body.Close()
	var version struct{ WebSocketDebuggerURL string }
	if res.StatusCode != 200 || json.NewDecoder(res.Body).Decode(&version) != nil || !localSocket(version.WebSocketDebuggerURL, e.Port, "/devtools/browser/") {
		return false
	}
	browser, err := Dial(ctx, version.WebSocketDebuggerURL)
	if err != nil {
		return false
	}
	defer browser.Close()
	raw, err := browser.Call(ctx, "SystemInfo.getProcessInfo", nil)
	var info struct {
		ProcessInfo []struct {
			Type string
			ID   int
		}
	}
	if err != nil || json.Unmarshal(raw, &info) != nil {
		return false
	}
	for _, p := range info.ProcessInfo {
		if p.Type == "browser" {
			return p.ID == e.pid
		}
	}
	return false
}

type viewport struct {
	Width, Height, Scale float64
	URL                  string
}

func (v viewport) matches(w, h int, page string) bool {
	return v.URL == page && v.Scale > 0 && math.Abs(v.Width*v.Scale-float64(w)) < 1 && math.Abs(v.Height*v.Scale-float64(h)) < 1
}

// DragTarget pins CSS geometry as well as the page. A zoom can preserve physical pixels.
type DragTarget struct {
	Endpoint
	observed viewport
}

const readViewport = "({width:innerWidth,height:innerHeight,scale:devicePixelRatio,url:location.href})"

// BindDrag leaves decorated windows on their native path when the page does not fill the screenshot.
func (e Endpoint) BindDrag(ctx context.Context, w, h int) *DragTarget {
	if !e.singlePage || !localSocket(e.Target.WebSocketURL, e.Port, "/devtools/page/"+e.Target.ID) {
		return nil
	}
	ctx, cancel := context.WithTimeout(ctx, time.Second)
	defer cancel()
	if !e.ownsBrowser(ctx) {
		return nil
	}
	s, err := Dial(ctx, e.Target.WebSocketURL)
	if err != nil {
		return nil
	}
	defer s.Close()
	var v viewport
	if s.EvalJSON(ctx, readViewport, &v) != nil || !v.matches(w, h, e.Target.URL) {
		return nil
	}
	return &DragTarget{Endpoint: e, observed: v}
}

// Drag accepts screenshot pixels only when the page fills the captured window.
// After mouse-down an error is never safe to retry through another input path.
func (e DragTarget) Drag(ctx context.Context, x, y, endX, endY float64, guard func(context.Context) error) error {
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	if !Enabled() || !e.ownsBrowser(ctx) {
		return ErrStale
	}
	targets, err := PageTargets(ctx, e.Port)
	if err != nil || !singlePage(targets, e.Target) {
		return ErrStale
	}
	s, err := Dial(ctx, e.Target.WebSocketURL)
	if err != nil {
		return ErrStale
	}
	defer s.Close()
	var v viewport
	if s.EvalJSON(ctx, readViewport, &v) != nil || v != e.observed {
		return ErrStale
	}
	x, y, endX, endY = x/v.Scale, y/v.Scale, endX/v.Scale, endY/v.Scale
	var slider bool
	hit := fmt.Sprintf(`(() => {
 const a = document.elementFromPoint(%f, %f)
 return a instanceof HTMLInputElement && a.type === "range" && !a.disabled &&
 a === document.elementFromPoint(%f, %f)
 })()`, x, y, endX, endY)
	if s.EvalJSON(ctx, hit, &slider) != nil {
		return ErrStale
	}
	if _, err = s.Call(ctx, "Input.setInterceptDrags", map[string]bool{"enabled": true}); err != nil {
		return ErrStale
	}
	defer func() {
		cleanup, stop := context.WithTimeout(context.Background(), time.Second)
		defer stop()
		s.Call(cleanup, "Input.setInterceptDrags", map[string]bool{"enabled": false})
	}()
	if err = guard(ctx); err != nil {
		return err
	}
	return gesture(ctx, s.Call, func() json.RawMessage { return s.dragData }, x, y, endX, endY, slider)
}

type callFunc func(context.Context, string, any) (json.RawMessage, error)

func gesture(ctx context.Context, call callFunc, data func() json.RawMessage, x, y, endX, endY float64, slider bool) (err error) {
	px, py := x, y
	mouse := func(c context.Context, kind string, buttons, count int) error {
		_, err := call(c, "Input.dispatchMouseEvent", map[string]any{"type": kind, "button": "left", "buttons": buttons, "clickCount": count, "x": px, "y": py})
		return err
	}
	drag := func(c context.Context, kind string) error {
		_, err := call(c, "Input.dispatchDragEvent", map[string]any{"type": kind, "x": px, "y": py, "data": data()})
		return err
	}
	if ctx.Err() != nil {
		return ctx.Err()
	}
	defer func() {
		cleanup, cancel := context.WithTimeout(context.Background(), time.Second)
		defer cancel()
		if err != nil && data() != nil {
			drag(cleanup, "dragCancel")
		}
		if release := mouse(cleanup, "mouseReleased", 0, 1); release != nil {
			err = release
		}
	}()
	if err = mouse(ctx, "mousePressed", 1, 1); err != nil {
		return err
	}
	if slider {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		px, py = endX, endY
		return mouse(ctx, "mouseMoved", 1, 0)
	}
	entered := false
	for i := 1; i <= 10; i++ {
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(16 * time.Millisecond):
		}
		px = x + (endX-x)*float64(i)/10
		py = y + (endY-y)*float64(i)/10
		if data() == nil {
			if err = mouse(ctx, "mouseMoved", 1, 0); err != nil {
				return err
			}
			if data() == nil {
				continue
			}
		}
		if !entered {
			if err = drag(ctx, "dragEnter"); err != nil {
				return err
			}
			entered = true
		}
		if err = drag(ctx, "dragOver"); err != nil {
			return err
		}
	}
	if ctx.Err() != nil {
		return ctx.Err()
	}
	if entered {
		return drag(ctx, "drop")
	}
	return nil
}
