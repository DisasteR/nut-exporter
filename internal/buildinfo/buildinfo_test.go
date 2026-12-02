// Copyright 2026 Benjamin Saiz
// SPDX-License-Identifier: Apache-2.0

package buildinfo

import (
	"runtime/debug"
	"testing"
)

// Catches: build-time values overridden by the toolchain's, a full or unmarked commit for a
// modified tree, a go install version ignored, and an empty version.
func TestResolve(t *testing.T) {
	vcs := func(rev, modified string) *debug.BuildInfo {
		return &debug.BuildInfo{Main: debug.Module{Version: "(devel)"}, Settings: []debug.BuildSetting{
			{Key: "vcs.revision", Value: rev}, {Key: "vcs.modified", Value: modified}}}
	}
	const rev = "2bc8c58f0e1d2c3b4a59687766554433221100ff"
	cases := []struct {
		name, ldv, ldr string
		bi             *debug.BuildInfo
		v, r           string
	}{
		{"release: values set at build time", "0.4.0", "abc", vcs(rev, "false"), "0.4.0", "abc"},
		{"version set, revision from the checkout", "0.4.0", "", vcs(rev, "false"), "0.4.0", "2bc8c58f0e1d"},
		{"clean checkout", "", "", vcs(rev, "false"), "devel-2bc8c58f0e1d", "2bc8c58f0e1d"},
		{"modified checkout", "", "", vcs(rev, "true"), "devel-2bc8c58f0e1d-dirty", "2bc8c58f0e1d-dirty"},
		{"go install", "", "", &debug.BuildInfo{Main: debug.Module{Version: "v0.4.0"}}, "v0.4.0", ""},
		{"no information", "", "", nil, "dev", ""},
		{"outside a checkout", "", "", &debug.BuildInfo{Main: debug.Module{Version: "(devel)"}}, "dev", ""},
	}
	for _, c := range cases {
		if v, r := Resolve(c.ldv, c.ldr, c.bi); v != c.v || r != c.r {
			t.Errorf("%s: %q %q, want %q %q", c.name, v, r, c.v, c.r)
		}
	}
}
