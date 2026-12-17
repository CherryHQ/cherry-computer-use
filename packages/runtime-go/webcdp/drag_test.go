package webcdp

import (
	"context"
	"encoding/json"
	"errors"
	"slices"
	"testing"
)

func TestDragBinding(t *testing.T) {
	p := Target{ID: "a", Type: "page", Title: "Fixture", URL: "file:///test", WebSocketURL: "ws://127.0.0.1:9432/devtools/page/a"}
	if !singlePage([]Target{p, {Type: "worker"}}, p) {
		t.Fatal("worker obscured unique page")
	}
	changed := p
	changed.URL += "#next"
	if singlePage([]Target{p, p}, p) || singlePage([]Target{changed}, p) {
		t.Fatal("accepted ambiguous or changed page")
	}
	v := viewport{Width: 500, Height: 300, Scale: 2, URL: p.URL}
	if !v.matches(1000, 600, p.URL) || v.matches(1000, 650, p.URL) || v.matches(1000, 600, changed.URL) {
		t.Fatal("viewport binding failed")
	}
	if localSocket("ws://example.org:9432/devtools/page/a", 9432, "/devtools/page/a") {
		t.Fatal("remote endpoint accepted")
	}
}

func TestDragInterception(t *testing.T) {
	for _, interrupt := range []bool{false, true} {
		ctx, cancel := context.WithCancel(context.Background())
		var events []string
		var data json.RawMessage
		call := func(c context.Context, method string, arg any) (json.RawMessage, error) {
			params := arg.(map[string]any)
			kind := params["type"].(string)
			events = append(events, kind)
			if c.Err() != nil {
				t.Fatalf("cleanup inherited cancellation: %v", events)
			}
			switch kind {
			case "mouseMoved":
				data = json.RawMessage(`{"items":[],"dragOperationsMask":1}`)
			case "dragOver":
				if interrupt {
					cancel()
				}
			case "drop":
				if params["x"] != float64(100) || params["y"] != float64(200) {
					t.Fatal("wrong endpoint")
				}
			}
			return nil, nil
		}
		err := gesture(ctx, call, func() json.RawMessage { return data }, 0, 0, 100, 200, false)
		cancel()
		if interrupt {
			if !errors.Is(err, context.Canceled) || !slices.Equal(events, []string{"mousePressed", "mouseMoved", "dragEnter", "dragOver", "dragCancel", "mouseReleased"}) {
				t.Fatalf("cancel: %v %v", events, err)
			}
		} else if err != nil || !slices.Equal(events[len(events)-2:], []string{"drop", "mouseReleased"}) {
			t.Fatalf("drop: %v %v", events, err)
		}
	}
}
func TestRangeUsesOneMoveAndReleasesOnFailure(t *testing.T) {
	var events []string
	failed := errors.New("motion failed")
	call := func(ctx context.Context, method string, args any) (json.RawMessage, error) {
		p := args.(map[string]any)
		kind := p["type"].(string)
		events = append(events, kind)
		if kind == "mouseMoved" {
			if p["x"] != float64(30) || p["y"] != float64(45) {
				t.Fatal("slider missed endpoint")
			}
			return nil, failed
		}
		return nil, nil
	}
	err := gesture(context.Background(), call, func() json.RawMessage { return nil }, 10, 45, 30, 45, true)
	if !errors.Is(err, failed) || !slices.Equal(events, []string{"mousePressed", "mouseMoved", "mouseReleased"}) {
		t.Fatalf("events %v, err %v", events, err)
	}
}
