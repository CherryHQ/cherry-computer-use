package desktop

import "testing"

func TestSliderMotionRequiresBothEndpoints(t *testing.T) {
	slider := Node{Role: "slider", Extents: &Rect{X: -120, Y: 50, Width: 100, Height: 12}}
	from := Point{X: -100, Y: 56}
	if !spansSlider(slider, from, Point{X: -21, Y: 55}) {
		t.Fatal("missed slider on secondary display")
	}
	if spansSlider(slider, from, Point{X: -20, Y: 55}) || spansSlider(slider, Point{X: -121, Y: 56}, from) {
		t.Fatal("shortened cross-control drag")
	}
	slider.Role = "panel"
	if spansSlider(slider, from, from) {
		t.Fatal("shortened ordinary drag")
	}
}

func TestWaylandSliderFrame(t *testing.T) {
	window := Rect{X: 262, Y: 234, Width: 500, Height: 300}
	obs := Observation{Window: Window{Extents: &Rect{Width: 532, Height: 342}}, Nodes: []Node{
		{Role: "document web", Parent: -1, Extents: &Rect{X: 16, Y: 10, Width: 500, Height: 300}},
		{Role: "slider", Parent: 0, Extents: &Rect{X: 42, Y: 130, Width: 448, Height: 8}},
	}}
	_, frame := sliderFrame(obs, 1, window)
	if frame == nil || !spansSlider(obs.Nodes[1], sliderPoint(Point{X: 512, Y: 358}, window, *frame), sliderPoint(Point{X: 400, Y: 358}, window, *frame)) {
		t.Fatal("missed slider inside a client-side shadow")
	}
	window.Width++
	if _, frame := sliderFrame(obs, 1, window); frame != nil {
		t.Fatal("accepted resized document")
	}
	obs.Window.Extents = &Rect{Width: window.Width, Height: window.Height}
	if _, frame := sliderFrame(obs, 1, window); frame != obs.Window.Extents {
		t.Fatal("missed window-local frame")
	}
}
