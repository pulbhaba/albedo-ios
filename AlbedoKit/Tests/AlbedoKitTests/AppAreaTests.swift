@testable import AlbedoKit
import Foundation
import Testing

struct AppAreaTests {
    @Test func readerSeesReaderAreasAndBecomeAWriter() {
        #expect(AppArea.allowed(for: [.user]) == [.novels, .library, .becomeWriter, .account])
        #expect(AppArea.start(for: [.user]) == .novels)
    }

    @Test func editorOnlySeesMyNovels() {
        #expect(AppArea.allowed(for: [.editor]) == [.myNovels, .account])
        #expect(AppArea.start(for: [.editor]) == .myNovels)
    }

    @Test func adminOnlySeesAdmin() {
        #expect(AppArea.allowed(for: [.admin]) == [.admin, .account])
        #expect(AppArea.start(for: [.admin]) == .admin)
    }

    @Test func rolesAreIndependent() {
        #expect(AppArea.allowed(for: [.user, .editor]) == [.novels, .library, .myNovels, .account])
        #expect(AppArea.allowed(for: [.editor, .admin]) == [.myNovels, .admin, .account])
        #expect(AppArea.allowed(for: [.user, .editor, .admin]) == [.novels, .library, .myNovels, .admin, .account])
        #expect(AppArea.start(for: [.editor, .admin]) == .myNovels)
        #expect(!AppArea.admin.isAllowed(for: [.user, .editor]))
        #expect(!AppArea.novels.isAllowed(for: [.admin]))
    }

    @Test func accountWithoutRolesGetsOnlyAccount() {
        #expect(AppArea.allowed(for: []) == [.account])
        #expect(AppArea.start(for: []) == .account)
    }

    @Test func readsAreaLinks() {
        func area(_ link: String) -> AppArea? {
            AppArea.linked(from: URL(string: link)!, scheme: "org.akbo.albedo.novels")
        }
        #expect(area("org.akbo.albedo.novels:/open/admin") == .admin)
        #expect(area("org.akbo.albedo.novels://open/my-novels") == .myNovels)
        #expect(area("org.akbo.albedo.novels:/oauth2redirect?code=1") == nil)
        #expect(area("org.akbo.albedo.novels://oauth2redirect/?code=1") == nil)
        #expect(area("org.akbo.albedo.novels:/open/unknown") == nil)
        #expect(area("https://example.com/open/admin") == nil)
    }
}
