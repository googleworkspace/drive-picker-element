#!/usr/bin/env bash
# Copyright 2026 Google LLC
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#      http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

set -euo pipefail

pack_dir="${RUNNER_TEMP}/npm-pack"
rm -rf "${pack_dir}"
mkdir -p "${pack_dir}"
manifest_list="${pack_dir}/packages.json"
echo '[]' > "${manifest_list}"

err_file="$(mktemp "${RUNNER_TEMP}/npm-view-err.XXXXXX")"
trap 'rm -f "${err_file}"' EXIT

for pkg_dir in packages/drive-picker-element packages/drive-picker-react; do
  pkg_name="$(jq -er '.name' "${pkg_dir}/package.json")"
  pkg_version="$(jq -er '.version' "${pkg_dir}/package.json")"

  if npm view "${pkg_name}@${pkg_version}" version --registry="https://registry.npmjs.org/" >/dev/null 2>"${err_file}"; then
    echo "${pkg_name}@${pkg_version} is already published on npm; skipping."
    continue
  fi

  if ! grep -Eq 'E404|404 Not Found' "${err_file}"; then
    echo "::error::Failed querying npm registry for ${pkg_name}@${pkg_version}:"
    cat "${err_file}" >&2
    exit 1
  fi

  pkg_out="${pack_dir}/$(basename "${pkg_dir}")"
  mkdir -p "${pkg_out}"
  # pnpm pack resolves workspace:* references before cloud authentication.
  pnpm --dir "${pkg_dir}" pack --pack-destination "${pkg_out}" >/dev/null
  shopt -s nullglob
  tarballs=("${pkg_out}"/*.tgz)
  if [ "${#tarballs[@]}" -ne 1 ]; then
    echo "::error::Expected exactly 1 packed tarball in ${pkg_out}, found ${#tarballs[@]}"
    exit 1
  fi
  tarball="${tarballs[0]}"
  tar_entries="$(tar -tzf "${tarball}")"
  if ! printf '%s\n' "${tar_entries}" | grep -Fxq 'package/package.json'; then
    echo "::error::Missing package/package.json in tarball: ${tarball}"
    exit 1
  fi
  if printf '%s\n' "${tar_entries}" | grep -Eq '(^|/)(gha-creds-[^/]*\.json|\.npmrc|manifest\.json)$'; then
    echo "::error::Unexpected credential or manifest file detected in tarball: ${tarball}"
    printf '%s\n' "${tar_entries}"
    exit 1
  fi

  tmp_list="$(mktemp "${RUNNER_TEMP}/packages-next.XXXXXX.json")"
  jq --arg name "${pkg_name}" --arg version "${pkg_version}" --arg tarball "${tarball}"     '. + [{name: $name, version: $version, tarball: $tarball}]'     "${manifest_list}" > "${tmp_list}"
  mv "${tmp_list}" "${manifest_list}"
  echo "Packed ${pkg_name}@${pkg_version} -> ${tarball}"
done
