#!/bin/zsh
set -eu
cd "${0:A:h}"
scratch="${WIGGLEROOM_WORK:-$PWD/build/.build}"
mkdir -p "$scratch/modules"
xcrun swiftc -swift-version 6 -module-cache-path "$scratch/modules" -parse-as-library Sources/{Files,Scanner,Review,ToolFolders,Boundary,Connection,Planner,Cleaner,Trend,FolderLens,ArchiveReview,StorageFacts,Weekly,Console}.swift Tests/*.swift -o "$scratch/checks"
# File-provider folders (including synced Documents) are intentionally ineligible.
runner="${scratch:A}/checks"
sandbox=$(mktemp -d /private/tmp/WiggleRoomTests.XXXXXXXX)
(cd "$sandbox" && "$runner")
rmdir "$sandbox"
