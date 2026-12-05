#!/bin/bash
#
# Fail if a GitHub Release already exists for the tag being released.
#
# Called by .github/workflows/release.yml's ci-gate job, which is the only
# caller. Takes the tag as its one argument.
#
# This exists because of how the v0.3.0 release failed. Publishing a
# GitHub Release through the web interface, with "Create new tag ... on
# publish", creates and pushes the tag as a side effect -- which triggers
# this workflow. So a release cut that way looks like the last step of
# RELEASE-SETUP.md's "Cutting a Release" and is in fact the first: it
# skips step 1, the version bump in package.json and package-lock.json
# and the CHANGELOG.md section, because that step is a pull request and
# the web interface never asks for one. The tag then points at a commit
# whose package.json still declares the previous version.
#
# tools/build-vsix.sh already refuses that tag, so nothing was published
# and nothing could be. What it could not do is say why. Its message is
# "tag v0.3.0 != package.json 0.2.0", which describes the symptom
# exactly and names neither the skipped step nor the hand-published
# release that skipped it. This check runs before any of that, in the
# gate, and names the cause.
#
# It is a heuristic about intent rather than a security control, and the
# distinction matters: this workflow's own github-release job creates the
# release at the end of a successful run, so "a release exists for this
# tag" is also exactly what a completed release looks like. The check
# reads, precisely, "something other than this run got here first". That
# makes it correct for the case it exists for and for a second attempt at
# an already-published tag, which should also stop. The cost is that
# re-running release.yml in full on a tag whose github-release job
# succeeded now fails here instead of republishing. That is the intended
# behaviour, not a limitation, but it is why RELEASE-SETUP.md's recovery
# notes say to delete the release along with the tag.
#
# A draft release is deliberately in scope. It does not create a tag and
# so cannot have triggered this run, but it is returned by this endpoint
# to a token with push access, and a draft sitting on the tag being
# released means someone is mid-way through doing this by hand. Better to
# stop and have them finish one way or the other.
#
# Usage:
#   tools/check-release-absent.sh <tag>
#
# Environment:
#   GH_TOKEN      a token that can read releases on GITHUB_REPOSITORY.
#                 ci-gate's contents: read is enough.
#   GITHUB_REPOSITORY  owner/name, as the runner sets it.

set -euo pipefail

die() {
    echo "check-release-absent: $*" >&2
    exit 1
}

[ "$#" -eq 1 ] || die "usage: $0 <tag>"

tag="$1"
[ -n "${tag}" ] || die "tag is empty: the caller's expression resolved to nothing"
[ -n "${GITHUB_REPOSITORY:-}" ] || die "GITHUB_REPOSITORY is not set"
[ -n "${GH_TOKEN:-}" ] || die "GH_TOKEN is not set"

# --include so the status line is on stdout, and the exit code ignored,
# because gh exits non-zero on a 404 -- which here is the success case.
# The status code is read rather than the body: "absent" and "present"
# are different codes, where both are JSON, and a guard that inferred
# absence from a body it failed to parse would fail open.
#
# `|| true` rather than relying on the pipeline, so that an exit code
# from gh does not end the script under set -e before the status line can
# be read. Nothing is piped for the same reason: with pipefail a pipeline
# would take gh's code regardless of what the reader did with it.
response=$(gh api --include "repos/${GITHUB_REPOSITORY}/releases/tags/${tag}" 2>/dev/null) || true

# The first line is "HTTP/<version> <code> <reason>". Anything else means
# gh produced no response at all -- no network, no token, a hostname that
# does not resolve -- which is not "no release exists" and must not be
# read as one.
status=$(printf '%s\n' "${response}" | sed -n '1s|^HTTP/[0-9.]* \([0-9][0-9][0-9]\).*|\1|p')
[ -n "${status}" ] || die "no HTTP status from the releases API; the call did not complete"

case "${status}" in
    404)
        # No release for this tag. This is the only case that passes.
        ;;
    200)
        die "a GitHub Release already exists for ${tag}.
A tag is pushed with git, not by publishing a GitHub Release: this
workflow's github-release job creates the release itself, at the end of a
successful run. Publishing one by hand creates the tag as a side effect
and so skips the version bump in RELEASE-SETUP.md's step 1, which leaves
package.json declaring the previous version and the build refusing the
tag. Delete the release and the tag, bump the version through a pull
request, then tag the merge the queue makes. See RELEASE-SETUP.md,
'Cutting a Release'."
        ;;
    *)
        die "the releases API returned HTTP ${status} for ${tag}, which is neither 200 nor 404"
        ;;
esac
