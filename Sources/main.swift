import Foundation

#if LAB
if MainActor.assumeIsolated({ runLab() }) { exit(0) }
#endif
PodLineApp.main()
