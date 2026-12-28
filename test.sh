#!/bin/zsh
set -eu
cd "${0:A:h}"
mkdir -p .build
swiftc -module-cache-path "$PWD/.build/modules" Sources/{Engine,Rules,ExactFolder,DotNet,ProjectRule,UnityOutput}.swift Tests/layouts.swift -o .build/layouts
.build/layouts
swiftc -module-cache-path "$PWD/.build/modules" Sources/{Engine,Rules,ExactFolder,DotNet,ProjectRule,UnityOutput}.swift Tests/smoke.swift -o .build/smoke
.build/smoke
swiftc -module-cache-path "$PWD/.build/modules" Sources/{Engine,Rules,ExactFolder,DotNet,ProjectRule,UnityOutput}.swift Tests/unity.swift -o .build/unity
.build/unity
swiftc -module-cache-path "$PWD/.build/modules" Sources/{Engine,Rules,ExactFolder,DotNet,ProjectRule,UnityOutput,DailyCheck}.swift Tests/daily.swift -o .build/daily
.build/daily
