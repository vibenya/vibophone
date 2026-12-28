#!/bin/sh
# Native UI smoke suite on Mac. Xcode boots the installed simulator automatically.
set -eu
cd "$(dirname "$0")/.."
exec xcodebuild -project BlueHour.xcodeproj -scheme BlueHour -configuration Debug \
  -destination "platform=iOS Simulator,name=${VIBOPHONE_SIMULATOR:-Vibophone Test}" \
  -derivedDataPath build-phone/simulator CODE_SIGNING_ALLOWED=NO \
  -parallel-testing-enabled NO -collect-test-diagnostics never \
  -only-testing:BlueHourUITests/BlueHourUITests/testFadingNoteRecallAndBasicSettingsPersist \
  -only-testing:BlueHourUITests/BlueHourUITests/testGlissandoLeavesOnePlayableMemory \
  -only-testing:BlueHourUITests/BlueHourUITests/testThreeRegistersRetapOctaveAndStableNavigation \
  -only-testing:BlueHourUITests/BlueHourUITests/testHarmonyCircleLabelsCentreResetAndNavigation \
  -only-testing:BlueHourUITests/BlueHourUITests/testSystemSettingsChangeNoteMemoryCapacity \
  -only-testing:BlueHourUITests/BlueHourUITests/testSynthCutoffSurvivesBackgroundAndRelaunch \
  -only-testing:BlueHourUITests/BlueHourUITests/testPresetRecallWhileRecordingAndAfterRelaunch \
  -only-testing:BlueHourUITests/BlueHourUITests/testFactorySoundsFollowInstrumentAndPersist \
  -only-testing:BlueHourUITests/BlueHourUITests/testLoopSafeZonePlaysWithoutRemembering \
  -only-testing:BlueHourUITests/BlueHourUITests/testFiveDemonstrationsCanBeTriedAndClosedWithoutAnswers \
  -only-testing:BlueHourUITests/BlueHourUITests/testHarmonyLoopRecordsChangesAndRestoresPaused \
  -only-testing:BlueHourUITests/BlueHourUITests/testPerformanceLibrarySavesTrimsReplaysAndSharesRenderedMix \
  -only-testing:BlueHourUITests/BlueHourUITests/testPerformanceLibraryArchivesAndRestoresEditableLoop \
  -only-testing:BlueHourUITests/BlueHourUITests/testRecordedTouchesLightUpEveryPlayingLoopAndRestore \
  test "$@"
