#!/usr/bin/env bash
set -euo pipefail

# Check the optimized DEX, since JVM tests run before shrinking.
analyzer="${ANDROID_HOME:-${ANDROID_SDK_ROOT:?}}/cmdline-tools/latest/bin/apkanalyzer"
code="$("$analyzer" dex code --class com.google.ai.edge.litertlm.SamplerConfig "$1")"
for method in 'getTopK()I' 'getTopP()D' 'getTemperature()D' 'getSeed()I'; do
  if ! grep '^\.method ' <<< "$code" | grep -F " $method" >/dev/null; then
    echo "Missing LiteRT-LM JNI method: SamplerConfig.$method" >&2
    exit 1
  fi
done
