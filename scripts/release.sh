#!/bin/sh
# Copyright 2026 Benjamin Saiz
# SPDX-License-Identifier: Apache-2.0
#
# release.sh <step>: steps of .github/workflows/release.yml, runnable locally. The image is built
# and pushed to a staging registry (STAGE, inside the job), tested and unpacked there, and only
# that digest is copied to the published repository (PUB): the published bytes are the tested
# ones, and PUB receives nothing untested. A published tag is never replaced.
#
# Environment: STAGE and PUB (image repositories), TAG (git tag vX.Y.Z), REV (commit), PUBLISH
# (true for a real release: tag, main, changelog and GitHub release checks), OUT (default dist),
# SMOKE_PLATFORMS (platforms smoke-tested, default all; only for a local run without emulation).
#
# Limits: a registry has no conditional write, so a tag written by someone else between the
# check and the write of publish (milliseconds) would be overwritten; only this workflow writes
# to PUB. A draft GitHub release left by an interrupted upload stops the release until deleted
# by hand. Images of the releases before this workflow are refused, never resumed.
#
#   check    tag format; for a release: tag on REV, REV on main, changelog entry, no release yet
#   state    new, or resume when PUB:<version> exists for REV (refused for another commit)
#   build    builds linux/amd64 and linux/arm64 with SBOM and provenance, pushes STAGE by digest
#   verify   smoke test of each platform's image (arm64 under emulation in release.yml),
#            binaries per platform, licences, SHA256SUMS
#   publish  tags <version> in PUB on the tested digest (idempotent)
#   notes    release notes: changelog section and image digest
#   tagged   the remote git tag still points to REV, and no GitHub release exists (just before
#            the copy to PUB and just before the GitHub release)
set -eu
step=${1:?usage: release.sh check|state|build|verify|publish|notes|tagged}
: "${STAGE:?}" "${PUB:?}" "${TAG:?}" "${REV:?}"
PUBLISH=${PUBLISH:-false} OUT=${OUT:-dist}
V=${TAG#v}
PLATFORMS="linux/amd64 linux/arm64"
SMOKE_PLATFORMS=${SMOKE_PLATFORMS:-$PLATFORMS}
# SBOM generator pinned like the BuildKit image of the builder (release.yml); not tracked by
# Dependabot, bump both by hand.
SBOM_GENERATOR=docker/buildkit-syft-scanner:1.13.0@sha256:a190379321cf51fba8c284a1834555b55e7bf58d577d574db23370461defc430
mkdir -p "$OUT"

die() { echo "release: $*" >&2; exit 1; }

# lookup REF: prints the digest of REF and returns 0; returns 3 only when the registry answers
# that REF does not exist. Any other answer fails with another code (die, from a subshell when
# called as $(lookup ...)): callers treat every code but 0 and 3 as an error.
lookup() {
	if found=$(docker buildx imagetools inspect "$1" --format '{{.Manifest.Digest}}' 2>"$OUT/lookup.err"); then
		echo "$found"
		return 0
	fi
	[ "$(cat "$OUT/lookup.err")" = "ERROR: $1: not found" ] || die "unexpected registry answer for $1: $(cat "$OUT/lookup.err")"
	return 3
}

# platform_digest REPO DIGEST PLATFORM: manifest digest of one platform of the index DIGEST.
platform_digest() {
	raw=$(docker buildx imagetools inspect --raw "$1@$2") || die "cannot read $1@$2"
	echo "$raw" | jq -er --arg os "${3%/*}" --arg arch "${3#*/}" \
		'.manifests[] | select(.platform.os == $os and .platform.architecture == $arch) | .digest' ||
		die "no $3 manifest in $1@$2"
}

# no_release: fails when a GitHub release, draft included, exists for TAG, or when one of the
# three sources does not answer. The REST releases list is served from a cache (over 9 min
# behind after a release on 2026-12-02): the direct tag lookup (published releases only) and
# the GraphQL list ordered by creation date (drafts included; up to date on 2026-12-02, while
# the same list without an explicit order was behind too) complete it. One source seeing TAG
# is enough; an error is never taken for an absence (no gh release view, which can turn a
# server error into "release not found").
no_release() {
	if gh api "repos/{owner}/{repo}/releases/tags/$TAG" --jq .tag_name >/dev/null 2>"$OUT/release.err"; then
		die "GitHub release $TAG already exists"
	fi
	grep -q '(HTTP 404)' "$OUT/release.err" ||
		die "cannot read GitHub release $TAG: $(cat "$OUT/release.err")"
	repo=$(gh repo view --json nameWithOwner --jq .nameWithOwner) || die "cannot read the GitHub repository"
	# shellcheck disable=SC2016 # GraphQL variables, not shell ones
	gql=$(gh api graphql --paginate -f owner="${repo%%/*}" -f name="${repo#*/}" -f query='
query($owner: String!, $name: String!, $endCursor: String) {
  repository(owner: $owner, name: $name) {
    releases(first: 100, after: $endCursor, orderBy: {field: CREATED_AT, direction: DESC}) {
      nodes { tagName isDraft }
      pageInfo { hasNextPage endCursor }
    }
  }
}' --jq ".data.repository.releases.nodes[] | select(.tagName == \"$TAG\") | .isDraft") ||
		die "cannot list GitHub releases (GraphQL)"
	rest=$(gh api --paginate 'repos/{owner}/{repo}/releases' --jq ".[] | select(.tag_name == \"$TAG\") | .draft") ||
		die "cannot list GitHub releases"
	case "$gql $rest" in
	*true*) die "a draft GitHub release $TAG exists (interrupted upload): delete it, then rerun" ;;
	*false*) die "GitHub release $TAG already exists" ;;
	esac
	[ -z "$gql$rest" ] || die "unexpected answer about GitHub release $TAG: $gql $rest"
}

# revision REPO DIGEST: org.opencontainers.image.revision label of a platform manifest.
revision() {
	docker pull -q "$1@$2" >/dev/null || die "cannot pull $1@$2"
	docker inspect --format '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$1@$2" ||
		die "cannot inspect $1@$2"
}

case $step in
check)
	echo "$TAG" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+$' || die "tag $TAG is not vX.Y.Z"
	[ "$PUBLISH" = true ] || { echo "rehearsal: tag, main, changelog and release checks skipped"; exit 0; }
	tagrev=$(git rev-parse "$TAG^{commit}") || die "no tag $TAG in the checkout"
	[ "$tagrev" = "$REV" ] || die "tag $TAG points to $tagrev, not $REV"
	git merge-base --is-ancestor "$REV" origin/main || die "$REV is not on main"
	grep -q "^## \[$V\] - " CHANGELOG.md || die "no CHANGELOG.md entry ## [$V]"
	no_release
	;;
state)
	rc=0
	d=$(lookup "$PUB:$V") || rc=$?
	if [ "$rc" = 0 ]; then
		for p in $PLATFORMS; do
			pm=$(platform_digest "$PUB" "$d" "$p")
			rev=$(revision "$PUB" "$pm")
			[ "$rev" = "$REV" ] || die "$PUB:$V ($p) exists for commit $rev, not $REV: refused"
		done
		echo "$d" >"$OUT/digest"
		echo "$PUB" >"$OUT/source"
		echo resume
	elif [ "$rc" = 3 ]; then
		echo new
	else
		exit 1
	fi
	;;
build)
	docker buildx build --platform "$(echo "$PLATFORMS" | tr ' ' ,)" \
		--build-arg VERSION="$V" --build-arg REVISION="$REV" --sbom="generator=$SBOM_GENERATOR" --provenance=mode=max \
		--output "type=image,name=$STAGE,push-by-digest=true,name-canonical=true,push=true" \
		--metadata-file "$OUT/build.json" .
	jq -er '."containerimage.digest"' "$OUT/build.json" >"$OUT/digest"
	echo "$STAGE" >"$OUT/source"
	echo "staged by digest: $STAGE@$(cat "$OUT/digest")"
	;;
verify)
	src=$(cat "$OUT/source") && d=$(cat "$OUT/digest")
	trap 'docker rm -f release-smoke >/dev/null 2>&1' EXIT
	for p in $SMOKE_PLATFORMS; do
		m=$(platform_digest "$src" "$d" "$p")
		rm -f "$OUT/metrics.txt"
		docker run -d --name release-smoke --platform "$p" -p 127.0.0.1:9199:9199 "$src@$m" -nut.server=127.0.0.1:1 >/dev/null ||
			die "smoke $p: cannot start"
		# Emulated platforms start slowly: up to 60 s.
		# Only a complete answer counts: a failed or truncated download leaves got empty.
		got=""
		for _ in $(seq 1 120); do
			curl -fsS http://127.0.0.1:9199/metrics -o "$OUT/metrics.txt" 2>/dev/null && { got=1; break; }
			sleep 0.5
		done
		[ -n "$got" ] || die "smoke $p: /metrics never answered"
		grep -q '^nut_server_up{server="default"} 0$' "$OUT/metrics.txt" || die "smoke $p: nut_server_up"
		grep -q "^nut_exporter_build_info{.*revision=\"$REV\"" "$OUT/metrics.txt" || die "smoke $p: revision"
		grep -q "^nut_exporter_build_info{.*version=\"$V\"" "$OUT/metrics.txt" || die "smoke $p: version"
		ver=$(docker run --rm --platform "$p" --entrypoint /nut-exporter "$src@$m" -version) || die "smoke $p: -version failed"
		[ "$ver" = "$V" ] || die "smoke $p: -version reports $ver, not $V"
		user=$(docker inspect -f '{{.Config.User}}' "$src@$m") || die "cannot inspect $src@$m"
		[ "$user" = 65534:65534 ] || die "smoke $p: user $user"
		docker rm -f release-smoke >/dev/null
		echo "smoke $p: ok"
	done
	for p in $PLATFORMS; do
		pm=$(platform_digest "$src" "$d" "$p")
		rev=$(revision "$src" "$pm")
		[ "$rev" = "$REV" ] || die "$p image is built from $rev, not $REV"
		id=$(docker create --platform "$p" "$src@$pm") || die "cannot create a $p container"
		docker cp "$id:/nut-exporter" "$OUT/nut-exporter-$TAG-linux-${p#*/}" || die "no binary in the $p image"
		if [ "$p" = linux/amd64 ]; then
			rm -rf "$OUT/licenses"
			docker cp "$id:/licenses" "$OUT/licenses" || die "no /licenses in the $p image"
		fi
		docker rm "$id" >/dev/null
	done
	test -f "$OUT/licenses/nut-exporter/LICENSE" || die "no project licence in the image"
	test -f "$OUT/licenses/go/LICENSE" || die "no Go licence in the image"
	tar -C "$OUT" -czf "$OUT/nut-exporter-$TAG-licenses.tar.gz" licenses
	(cd "$OUT" && sha256sum nut-exporter-"$TAG"-* >SHA256SUMS && cat SHA256SUMS)
	;;
publish)
	src=$(cat "$OUT/source") && d=$(cat "$OUT/digest")
	for t in "$V"; do
		rc=0
		cur=$(lookup "$PUB:$t") || rc=$?
		if [ "$rc" = 0 ]; then
			[ "$cur" = "$d" ] || die "$PUB:$t is $cur, not the tested $d: refused"
			echo "$PUB:$t already on $d"
			continue
		fi
		[ "$rc" = 3 ] || exit 1
		docker buildx imagetools create -t "$PUB:$t" "$src@$d" || die "cannot tag $PUB:$t"
		cur=$(lookup "$PUB:$t") || die "$PUB:$t missing after tagging"
		[ "$cur" = "$d" ] || die "$PUB:$t is $cur after tagging, not $d"
	done
	;;
notes)
	sect="[$V]"
	# Rehearsal: the first section, whatever it is.
	[ "$PUBLISH" = true ] || sect=$(grep -m1 '^## \[' CHANGELOG.md | sed 's/^## //; s/ .*//')
	awk -v t="## $sect" 'index($0, t) == 1 {f = 1; next} /^## / {f = 0} f' CHANGELOG.md >"$OUT/notes.md"
	[ -s "$OUT/notes.md" ] || die "empty notes for $sect"
	d=$(cat "$OUT/digest")
	raw=$(docker buildx imagetools inspect --raw "$PUB@$d") || die "cannot read $PUB@$d"
	att=$(echo "$raw" | jq '[.manifests[] | select(.annotations["vnd.docker.reference.type"] == "attestation-manifest")] | length')
	extra=""
	[ "$att" -gt 0 ] && extra="; SBOM and provenance attached"
	printf '\nImage: `%s@%s` (linux/amd64, linux/arm64%s)\n' "$PUB" "$d" "$extra" >>"$OUT/notes.md"
	cat "$OUT/notes.md"
	;;
tagged)
	refs=$(git ls-remote --exit-code origin "refs/tags/$TAG" "refs/tags/$TAG^{}") || die "cannot read remote tag $TAG"
	# An annotated tag lists its commit as <tag>^{}; a lightweight tag points to it directly.
	remote=$(echo "$refs" | awk -v p="refs/tags/$TAG^{}" '$2 == p {print $1}')
	[ -n "$remote" ] || remote=$(echo "$refs" | awk -v p="refs/tags/$TAG" '$2 == p {print $1}')
	[ "$remote" = "$REV" ] || die "remote tag $TAG now points to $remote, not $REV"
	no_release
	;;
*)
	die "unknown step $step"
	;;
esac
