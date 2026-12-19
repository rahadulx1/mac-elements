import Foundation
@testable import CleanerKit

/// Tests of internal hooks (injected owner lookups, device checks) that can't be staged as a
/// non-root user in FakeHome.
func internalTests() {
    test("systemCacheOwnedBySystemRoleAccountSkipped") {
        let h = FakeHome(); defer { h.cleanup() }
        let dir = h.root/"Library/Caches"
        func keep(_ uid: uid_t?) -> Bool {
            Catalog.isThirdPartySystemCache("com.vendor.y", in: dir, root: h.root, ownerUID: { _ in uid })
        }
        expect(keep(0), "root-owned third party")
        expect(keep(501), "user-owned")
        expect(!keep(1)); expect(!keep(88), "_windowserver"); expect(!keep(499))
        expect(!keep(nil), "unknown owner")
        expect(!Catalog.isThirdPartySystemCache("ColorSync", in: dir, root: h.root, ownerUID: { _ in 0 }))
        expectEqual(Catalog.lstatOwner(h.root), getuid())
    }
}
