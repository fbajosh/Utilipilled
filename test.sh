#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
mkdir -p .build/module-cache
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
swift run --disable-sandbox --scratch-path .build --cache-path .build/cache --config-path .build/config --security-path .build/security CameraQuietTests

swiftc -module-cache-path .build/module-cache Sources/Utilipilled/Pills/KeepAwake/KeepAwake.swift Support/check_keep_awake.swift -framework IOKit -o .build/KeepAwakeChecks
.build/KeepAwakeChecks

swiftc -module-cache-path .build/module-cache Sources/Utilipilled/Pills/PercentageHider/PercentageHider.swift Support/check_percentage_hider.swift -framework IOKit -o .build/PercentageHiderChecks
.build/PercentageHiderChecks

swiftc -module-cache-path .build/module-cache Sources/Utilipilled/Pills/ClaudeTarget/ClaudeTarget.swift Support/check_claude_target.swift -o .build/ClaudeTargetChecks
.build/ClaudeTargetChecks

swiftc -module-cache-path .build/module-cache Sources/Utilipilled/Pills/SwitcherHider/SwitcherLayout.swift Sources/Utilipilled/Pills/SwitcherHider/ApplicationHistory.swift Sources/Utilipilled/Pills/SwitcherHider/ExclusionStore.swift Sources/Utilipilled/Pills/SwitcherHider/KeyboardInterceptor.swift Support/check_switcher_hider.swift -framework AppKit -framework ApplicationServices -o .build/SwitcherHiderChecks
.build/SwitcherHiderChecks

python3 Support/test_switcher_measurements.py

swiftc -module-cache-path .build/module-cache Sources/Utilipilled/FileOperations/OutputFiles.swift Sources/Utilipilled/Pills/BatchPlease/RenameEngine.swift Support/check_batch_rename.swift -o .build/BatchRenameChecks
.build/BatchRenameChecks

swiftc -module-cache-path .build/module-cache Sources/Utilipilled/Pills/StatisticsSeven/{SystemMetrics,HardwareMetrics,GPUReport,WeatherMetrics,NetworkLinkMetrics}.swift Support/check_system_metrics.swift -framework IOKit -o .build/SystemMetricChecks
.build/SystemMetricChecks

swiftc -module-cache-path .build/module-cache Sources/Utilipilled/FileOperations/{OutputFiles,FinderContext}.swift Sources/Utilipilled/Pills/SkibidiClipboard/{ClipboardFile,ClipboardSaveMenu,SkibidiClipboard}.swift Support/check_clipboard_files.swift -o .build/ClipboardFileChecks
.build/ClipboardFileChecks

swiftc -module-cache-path .build/module-cache Sources/Utilipilled/FileOperations/OutputFiles.swift Sources/Utilipilled/Pills/BatchPlease/{MediaBatch,MediaEngines}.swift Support/check_media_batch.swift -o .build/MediaBatchChecks
.build/MediaBatchChecks

swiftc -module-cache-path .build/module-cache Sources/Utilipilled/Pills/ScreenRuler/{RulerGeometry,RulerDisplay,RulerOverlay,RulerShortcut}.swift Support/check_screen_ruler.swift -framework Carbon -o .build/ScreenRulerChecks
.build/ScreenRulerChecks
