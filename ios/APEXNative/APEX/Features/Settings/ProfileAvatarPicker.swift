import SwiftUI
import PhotosUI

/// The profile picture, and the way to change it.
///
/// Falls back to the built-in portrait for the bespoke accounts and to initials
/// for everyone else, so a new account has something reasonable before it has
/// chosen anything.
struct ProfileAvatarPicker: View {
    @Environment(AppSession.self) private var session
    @State private var language = LanguageState.shared
    @State private var picked: PhotosPickerItem?
    @State private var uploading = false
    @State private var preview: UIImage?
    @State private var uploadTask: Task<Void, Never>?
    @State private var uploadID: UUID?

    private var profile: Profile? { session.profile }

    var body: some View {
        // The picker builds its label off the main actor, so it gets the values and not this view.
        PhotosPicker(selection: $picked, matching: .images, photoLibrary: .shared()) { [profile, preview, uploading] in
            ZStack {
                Self.avatar(preview, profile)
                    .frame(width: 76, height: 76)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.10), radius: 10, y: 4)

                if uploading {
                    Circle().fill(.black.opacity(0.35)).frame(width: 76, height: 76)
                    ProgressView().tint(.white)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "camera.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(APEXColor.violet, in: Circle())
                    .overlay(Circle().stroke(.white, lineWidth: 1.5))
            }
        }
        .buttonStyle(.plain)
        .disabled(session.isDeveloperSandbox)
        .accessibilityLabel(language.text("Change profile picture"))
        .onChange(of: picked) { _, item in
            guard !session.isDeveloperSandbox, let item,
                  let operation = session.accountOperationLease() else { return }
            let requestID = UUID()
            uploadTask?.cancel()
            uploadID = requestID
            uploading = true
            uploadTask = Task {
                await upload(item, operation: operation, requestID: requestID)
            }
        }
        .onChange(of: profile?.userID) { _, _ in
            /* A locally prepared preview is private account state too. Clear
               it at the same instant the visible identity changes instead of
               waiting for an in-flight upload to return. */
            preview = nil
            picked = nil
            uploadTask?.cancel()
            uploadTask = nil
            uploadID = nil
            uploading = false
        }
    }

    @ViewBuilder
    nonisolated private static func avatar(_ preview: UIImage?, _ profile: Profile?) -> some View {
        if let preview {
            Image(uiImage: preview).resizable().scaledToFill()
        } else {
            AccountPortrait(profile: profile)
        }
    }

    private func upload(
        _ item: PhotosPickerItem,
        operation: AccountOperationLease,
        requestID: UUID
    ) async {
        defer {
            if uploadID == requestID {
                uploading = false
                uploadTask = nil
            }
        }
        let data: Data
        do {
            guard let loaded = try await item.loadTransferable(type: Data.self) else {
                throw AvatarUploadError.unreadableImage
            }
            data = loaded
        } catch is CancellationError {
            return
        } catch {
            guard uploadID == requestID,
                  session.accountOperationIsCurrent(operation) else { return }
            session.alertMessage = language.text("That picture could not be read.")
            return
        }
        guard uploadID == requestID,
              session.accountOperationIsCurrent(operation),
              let image = UIImage(data: data),
            /* Resized and compressed here, on the phone. A camera roll photo is
               routinely several megabytes and is about to be shown at 76
               points across. */
            let prepared = AvatarImage.prepare(image)
        else {
            if uploadID == requestID, session.accountOperationIsCurrent(operation) {
                session.alertMessage = language.text("That picture could not be read.")
            }
            return
        }
        do {
            try await session.setAvatar(data: prepared, operation: operation)
            guard uploadID == requestID,
                  session.accountOperationIsCurrent(operation) else { return }
            preview = UIImage(data: prepared)
        } catch is CancellationError {
            return
        } catch {
            guard uploadID == requestID,
                  session.accountOperationIsCurrent(operation) else { return }
            session.alertMessage = AuthFailureCopy.key(for: error)
        }
    }
}

private enum AvatarUploadError: Error {
    case unreadableImage
}

/// Render a bundled face only for the account that owns that portrait.
struct AccountPortrait: View {
    let profile: Profile?

    var body: some View {
        AccountPortraitContent(profile: profile)
            .id(profile?.userID)
    }
}

private struct AccountPortraitContent: View {
    @Environment(AppSession.self) private var session
    let profile: Profile?
    @State private var photoURL: URL?

    var body: some View {
        Group {
            if let photoURL, profile?.avatarPath != nil {
                AsyncImage(url: photoURL) { phase in
                    if let image = phase.image { image.resizable() }
                    else { fallback }
                }
            } else {
                fallback
            }
        }
        .task(id: profile) {
            photoURL = nil
            guard let profile, profile.avatarPath != nil,
                  let operation = session.accountOperationLease(),
                  operation.ownerID == profile.userID,
                  let url = try? await session.signedAvatarURL(operation: operation),
                  !Task.isCancelled, session.accountOperationIsCurrent(operation) else { return }
            photoURL = url
        }
    }

    @ViewBuilder private var fallback: some View {
        if !session.isDeveloperSandbox, let profile,
           ProfileIntegrityPolicy.authorizedProtocol(for: profile) != nil {
            PortraitImage(name: profile.persona.portraitName)
        } else {
            Image(systemName: "person.crop.circle.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(APEXColor.violet.opacity(0.65))
                .accessibilityHidden(true)
        }
    }
}
