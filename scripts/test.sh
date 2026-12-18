#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEST_DIR="$(mktemp -d "${TMPDIR:-/tmp/}weclaw-send-tests.XXXXXX")"
trap 'rm -rf "$TEST_DIR"' EXIT

swift build --package-path "$ROOT" --product weclaw
python3 -m unittest discover -s "$ROOT/Tests/CLIChecks" -p 'test_*.py'
swiftc -parse-as-library \
    "$ROOT/Sources/WeClawSend/CLIInstaller.swift" \
    "$ROOT/Tests/CLIInstallerChecks/main.swift" \
    -o "$TEST_DIR/cli-installer-checks"
"$TEST_DIR/cli-installer-checks"

swiftc -parse-as-library \
    "$ROOT/Sources/WeClawSend/CLIInstaller.swift" \
    "$ROOT/Sources/WeClawSend/AgentMCPInstaller.swift" \
    "$ROOT/Tests/MCPInstallerChecks/main.swift" \
    -o "$TEST_DIR/mcp-installer-checks"
"$TEST_DIR/mcp-installer-checks"

swiftc -parse-as-library \
    "$ROOT/Sources/WeClawInboxPaths/InboxStoragePaths.swift" \
    "$ROOT/Sources/WeClawInboxPaths/MCPInbox.swift" \
    "$ROOT/Tests/MCPInboxChecks/main.swift" \
    -o "$TEST_DIR/mcp-inbox-checks"
"$TEST_DIR/mcp-inbox-checks"

python3 -m unittest discover \
    -s "$ROOT/Tests/DaVinciPluginChecks" \
    -p 'test_*.py'

plutil -lint "$ROOT/Resources/Info.plist" >/dev/null
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDocumentTypes:0:LSItemContentTypes:0' "$ROOT/Resources/Info.plist")" == "public.movie" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDocumentTypes:0:LSHandlerRank' "$ROOT/Resources/Info.plist")" == "Alternate" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :NSServices:0:NSMessage' "$ROOT/Resources/Info.plist")" == "sendSelectedFiles" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :NSServices:1:NSMessage' "$ROOT/Resources/Info.plist")" == "addSelectedFilesToBasket" ]]
[[ -n "$(/usr/libexec/PlistBuddy -c 'Print :NSAppleEventsUsageDescription' "$ROOT/Resources/Info.plist")" ]]
if /usr/libexec/PlistBuddy -c 'Print :NSServices:0:NSKeyEquivalent' "$ROOT/Resources/Info.plist" >/dev/null 2>&1; then
    exit 1
fi
if /usr/libexec/PlistBuddy -c 'Print :NSServices:1:NSKeyEquivalent' "$ROOT/Resources/Info.plist" >/dev/null 2>&1; then
    exit 1
fi
APP_CHANNEL="$(/usr/libexec/PlistBuddy -c 'Print :WeClawReleaseChannel' "$ROOT/Resources/Info.plist")"
[[ "$APP_CHANNEL" == "stable" || "$APP_CHANNEL" == "beta" ]]

"$ROOT/scripts/build-premiere-plugin.sh"

node --test \
    "$ROOT/Tests/WebFunctions/"*.test.mjs

swiftc \
    -framework AppKit \
    -framework Carbon \
    -framework CFNetwork \
    -framework CoreServices \
    -framework Network \
    -framework Security \
    -framework ServiceManagement \
    -framework SwiftUI \
    -framework UniformTypeIdentifiers \
    -I "$ROOT/Sources/CCommonCrypto" \
    -Xcc -fmodule-map-file="$ROOT/Sources/CCommonCrypto/module.modulemap" \
    "$ROOT/Sources/WeClawSend/PasteboardURLs.swift" \
    "$ROOT/Sources/WeClawSend/StatusItemDropView.swift" \
    "$ROOT/Sources/WeClawSend/FinderServiceProvider.swift" \
    "$ROOT/Sources/WeClawSend/FinderSelectionReader.swift" \
    "$ROOT/Sources/WeClawSend/FinderShortcutController.swift" \
    "$ROOT/Sources/WeClawSend/ShelfGlobalShortcut.swift" \
    "$ROOT/Sources/WeClawSend/AppSettings.swift" \
    "$ROOT/Sources/WeClawSend/FileIntakeArbiter.swift" \
    "$ROOT/Sources/WeClawSend/FolderWatchModels.swift" \
    "$ROOT/Sources/WeClawSend/FolderWatchStore.swift" \
    "$ROOT/Sources/WeClawSend/FolderWatchService.swift" \
    "$ROOT/Sources/WeClawSend/ShelfActivationController.swift" \
    "$ROOT/Sources/WeClawSend/ShelfModel.swift" \
    "$ROOT/Sources/WeClawSend/BasketConversion.swift" \
    "$ROOT/Sources/WeClawSend/FFmpegSupport.swift" \
    "$ROOT/Sources/WeClawSend/BasketTextClipStore.swift" \
    "$ROOT/Sources/WeClawSend/BasketImageClipStore.swift" \
    "$ROOT/Sources/WeClawSend/BasketTextFormatting.swift" \
    "$ROOT/Sources/WeClawSend/ShelfPresentationMode.swift" \
    "$ROOT/Sources/WeClawSend/BasketReaderRouter.swift" \
    "$ROOT/Sources/WeClawSend/ReaderWindowSizing.swift" \
    "$ROOT/Sources/WeClawSend/FileBasketArchiver.swift" \
    "$ROOT/Sources/WeClawSend/FileBasketStore.swift" \
    "$ROOT/Sources/WeClawSend/ShelfSessionState.swift" \
    "$ROOT/Sources/WeClawSend/UpdateManager.swift" \
    "$ROOT/Sources/WeClawSend/UpdateCheckReporter.swift" \
    "$ROOT/Sources/WeClawSend/AccountPresenceReporter.swift" \
    "$ROOT/Sources/WeClawSend/PopoverAutoClosePolicy.swift" \
    "$ROOT/Sources/WeClawSend/TransferRecord.swift" \
    "$ROOT/Sources/WeClawSend/TransferQueuePresentation.swift" \
    "$ROOT/Sources/WeClawSend/Brand.swift" \
    "$ROOT/Sources/WeClawSend/NotchDropController.swift" \
    "$ROOT/Sources/WeClawSend/WeChatCredentials.swift" \
    "$ROOT/Sources/WeClawSend/WeChatCrypto.swift" \
    "$ROOT/Sources/WeClawInboxPaths/InboxStoragePaths.swift" \
    "$ROOT/Sources/WeClawSend/WeClawSettingsPage.swift" \
    "$ROOT/Sources/WeClawSend/WeChatInbox.swift" \
    "$ROOT/Sources/WeClawSend/ScheduledSendPlan.swift" \
    "$ROOT/Sources/WeClawSend/WeChatService.swift" \
    "$ROOT/Sources/WeClawSend/SendCoordinator.swift" \
    "$ROOT/Sources/WeClawSend/SendResultNotificationBatch.swift" \
    "$ROOT/Sources/WeClawSend/DiagnosticExporter.swift" \
    "$ROOT/Sources/WeClawInboxPaths/MCPInbox.swift" \
    "$ROOT/Sources/WeClawInboxPaths/MCPToolCatalog.swift" \
    "$ROOT/Sources/WeClawSend/MCPHTTPServer.swift" \
    "$ROOT/Sources/WeClawSend/EmbeddedBridgeServer.swift" \
    "$ROOT/Tests/ComponentChecks/main.swift" \
    -o "$TEST_DIR/component-checks"
"$TEST_DIR/component-checks"
swiftc -parse-as-library \
    "$ROOT/Sources/WeClawSend/ShelfModel.swift" \
    "$ROOT/Sources/WeClawSend/BasketConversion.swift" \
    "$ROOT/Sources/WeClawSend/FFmpegSupport.swift" \
    "$ROOT/Tests/ConversionChecks/main.swift" \
    -o "$TEST_DIR/conversion-checks"
"$TEST_DIR/conversion-checks"
swiftc -parse-as-library \
    "$ROOT/Sources/WeClawSend/ShelfModel.swift" \
    "$ROOT/Sources/WeClawSend/BasketConversion.swift" \
    "$ROOT/Sources/WeClawSend/FFmpegSupport.swift" \
    "$ROOT/Tests/FolderConversionChecks/main.swift" \
    -o "$TEST_DIR/folder-conversion-checks"
"$TEST_DIR/folder-conversion-checks"
swift build --package-path "$ROOT" --scratch-path "$TEST_DIR/swift-build" -c release
