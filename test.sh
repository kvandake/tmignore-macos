#!/bin/zsh
set -eu
cd "${0:A:h}"
mkdir -p .build
swiftc -module-cache-path "$PWD/.build/modules" Sources/{Engine,Rules,ExactFolder,DotNet,ProjectRule}.swift Tests/smoke.swift -o .build/smoke
.build/smoke
