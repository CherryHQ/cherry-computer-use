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
