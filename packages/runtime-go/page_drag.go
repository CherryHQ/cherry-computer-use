package sdkruntime

import (
	"context"
	"errors"

	"github.com/CherryHQ/cherry-computer-use/packages/runtime-go/webcdp"
)

// BindPageDrag records a page only for an unambiguous screenshot-backed observation.
func (o *Observation) BindPageDrag(ctx context.Context, endpoint *webcdp.Endpoint) {
	if image := o.Screenshot.Image; image != nil && endpoint != nil {
		o.PageDrag = endpoint.BindDrag(ctx, image.Width, image.Height)
	}
}

// DragPage uses only the endpoint captured alongside these screenshot coordinates.
func (o Observation) DragPage(ctx context.Context, a Action) (string, error) {
	image := o.Screenshot.Image
	if image == nil || o.PageDrag == nil {
		return "", Error("STALE_SNAPSHOT", "Page drag needs a window screenshot")
	}
	for _, p := range []*Point{a.From, a.To} {
		if p == nil || p.X < 0 || p.Y < 0 || p.X >= float64(image.Width) || p.Y >= float64(image.Height) {
			return "", Error("INVALID_ARGUMENT", "Drag is outside the observed window")
		}
	}
	err := o.PageDrag.Drag(ctx, a.From.X, a.From.Y, a.To.X, a.To.Y, CheckInputGap)
	if err == nil {
		return "page", nil
	}
	if errors.Is(err, webcdp.ErrStale) {
		return "", Error("STALE_SNAPSHOT", "Page identity or viewport could not be verified")
	}
	var domain *DomainError
	if errors.As(err, &domain) {
		return "", domain
	}
	return "", &DomainError{Code: "TARGET_UNAVAILABLE", Message: "Page gesture interrupted", Effect: "possible"}
}
