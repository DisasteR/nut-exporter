// Copyright 2026 Benjamin Saiz
// SPDX-License-Identifier: Apache-2.0

// Package buildinfo resolves the version and revision exported by nut_exporter_build_info.
package buildinfo

import "runtime/debug"

// Resolve returns the version and revision of the binary, in order of precedence:
//   - the values set at build time (-ldflags -X: release tag and commit);
//   - the module version, for a binary installed with go install module@vX.Y.Z;
//   - the commit the Go toolchain records when building in a git checkout (vcs.revision),
//     suffixed with "-dirty" when the tree was modified.
//
// Otherwise the version is "dev" and the revision is empty.
func Resolve(ldVersion, ldRevision string, bi *debug.BuildInfo) (version, revision string) {
	version, revision = ldVersion, ldRevision
	var vcsRev string
	var dirty bool
	if bi != nil {
		for _, s := range bi.Settings {
			switch s.Key {
			case "vcs.revision":
				vcsRev = s.Value
			case "vcs.modified":
				dirty = s.Value == "true"
			}
		}
	}
	if revision == "" && vcsRev != "" {
		revision = vcsRev
		if len(revision) > 12 {
			revision = revision[:12]
		}
		if dirty {
			revision += "-dirty"
		}
	}
	if version == "" && bi != nil && bi.Main.Version != "" && bi.Main.Version != "(devel)" {
		version = bi.Main.Version
	}
	if version == "" && revision != "" {
		version = "devel-" + revision
	}
	if version == "" {
		version = "dev"
	}
	return version, revision
}
