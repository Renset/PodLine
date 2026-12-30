import AppKit

#if LAB
if MainActor.assumeIsolated({ runLab() }) { exit(0) }
#endif
// Two copies would fight over the sound, and the second one would take the saved volume of the first for a leftover of a crash.
if let id = Bundle.main.bundleIdentifier, NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != getpid() && !$0.isTerminated }) { exit(0) }
PodLineApp.main()
