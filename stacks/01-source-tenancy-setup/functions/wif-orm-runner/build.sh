#!/usr/bin/env bash
# Builds the code archive contents of the wif-orm-runner function into .build/wif-orm-runner/:
#   function/func.py
#   python/            dependencies (oci) for the Functions runtime: Linux x86_64, CPython 3.12
#
# Run this before `terraform plan` / `terraform apply`. No Docker is needed: pip downloads
# prebuilt wheels for the target platform.
set -euo pipefail

stack_dir="$(cd "$(dirname "$0")/../.." && pwd)"
src_dir="${stack_dir}/functions/wif-orm-runner"
out_dir="${stack_dir}/.build/wif-orm-runner"

rm -rf "${out_dir}"
mkdir -p "${out_dir}/function" "${out_dir}/python"

cp "${src_dir}/func.py" "${out_dir}/function/"

python3 -m pip install \
  --quiet \
  --disable-pip-version-check \
  --no-warn-conflicts \
  --no-compile \
  --implementation cp \
  --python-version 3.12 \
  --platform manylinux2014_x86_64 \
  --platform manylinux_2_28_x86_64 \
  --platform manylinux_2_34_x86_64 \
  --only-binary=:all: \
  --target "${out_dir}/python" \
  --requirement "${src_dir}/requirements.txt"

echo "Built: ${out_dir} ($(du -sh "${out_dir}" | cut -f1))"
