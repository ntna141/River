if [[ ${GITHUB_REF:-} == refs/tags/* ]]; then
  tag="${GITHUB_REF#refs/tags/}"
  if [[ ! "$tag" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
    echo "Expected a release tag like v1.2.3." >&2
    exit 1
  fi
  VERSION="${tag#v}"
  BUILD_NUMBER="${GITHUB_RUN_NUMBER:?Missing GitHub Actions run number}"
else
  VERSION="$(sed -nE 's/^ *MARKETING_VERSION: *"?([^"]+)"?$/\1/p' project.yml)"
  BUILD_NUMBER="$(sed -nE 's/^ *CURRENT_PROJECT_VERSION: *"?([^"]+)"?$/\1/p' project.yml)"
fi

VERSION_SETTINGS=("MARKETING_VERSION=${VERSION:?Missing marketing version}" "CURRENT_PROJECT_VERSION=${BUILD_NUMBER:?Missing build number}")
