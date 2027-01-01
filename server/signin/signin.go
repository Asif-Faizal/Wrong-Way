// Package signin checks the tokens with which Google and Apple say who somebody
// is. Nothing but their number for that person is used.
package signin

import (
	"context"
	_ "embed"
	"errors"
	"os"
	"slices"
	"strings"

	"github.com/coreos/go-oidc/v3/oidc"
)

var (
	ErrNo   = errors.New("not a valid sign-in")
	ErrDown = errors.New("cannot reach whoever could check this sign-in")
)

//go:embed ids.env
var ids string

type issuer struct {
	verify *oidc.IDTokenVerifier
	apps   []string // the apps a token may have been made for
}

// Check knows who may sign people in. The zero value knows nobody.
type Check struct{ issuers map[string]issuer }

// New reads ids.env. An environment variable of the same name goes first.
func New(ctx context.Context) *Check {
	id := map[string]string{}
	for line := range strings.Lines(ids) {
		if k, v, ok := strings.Cut(strings.TrimSpace(line), "="); ok && k[0] != '#' {
			if e, set := os.LookupEnv(k); set {
				v = e
			}
			id[k] = strings.TrimSpace(v)
		}
	}
	c := &Check{}
	if id["GOOGLE_WEB"] == "" {
		return c
	}
	// Each fetches keys when it first needs them, and keeps them.
	c.Add("google", "https://accounts.google.com", oidc.NewRemoteKeySet(ctx, "https://www.googleapis.com/oauth2/v3/certs"), id["GOOGLE_WEB"], id["GOOGLE_IOS"])
	c.Add("apple", "https://appleid.apple.com", oidc.NewRemoteKeySet(ctx, "https://appleid.apple.com/auth/keys"), id["APPLE_APP"])
	return c
}

// Add lets an issuer sign people in to these apps.
func (c *Check) Add(name, url string, keys oidc.KeySet, apps ...string) {
	if c.issuers == nil {
		c.issuers = map[string]issuer{}
	}
	apps = slices.DeleteFunc(apps, func(a string) bool { return a == "" })
	c.issuers[name] = issuer{oidc.NewVerifier(url, keys, &oidc.Config{SkipClientIDCheck: true}), apps}
}

// Needed is whether playing takes an account.
func (c *Check) Needed() bool { return c != nil && len(c.issuers) > 0 }

// Who is the issuer's own number for whoever this token is about.
func (c *Check) Who(ctx context.Context, name, token string) (string, error) {
	if c == nil {
		return "", ErrNo
	}
	i, ok := c.issuers[name]
	if !ok {
		return "", ErrNo
	}
	t, err := i.verify.Verify(ctx, token)
	if err != nil {
		if strings.Contains(err.Error(), "fetching keys") {
			return "", errors.Join(ErrDown, err)
		}
		return "", errors.Join(ErrNo, err)
	}
	if t.Subject == "" || !slices.ContainsFunc(t.Audience, func(a string) bool { return slices.Contains(i.apps, a) }) {
		return "", ErrNo
	}
	return t.Subject, nil
}
