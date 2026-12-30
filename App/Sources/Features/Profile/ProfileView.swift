import PhotosUI
import SwiftUI
import AppCore

/// Who the player is to others: the username and the picture. Nothing else is on this screen.
struct ProfileView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.hapticsOn) private var hapticsOn
    @State private var name = ""
    @State private var picked: PhotosPickerItem?
    @State private var loadingPhoto = false
    @State private var photoFailed = false
    @FocusState private var editingName: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                ScreenTitle(title: "Profile")

                Avatar(profile: store.profile, size: 128, ring: 5)
                    .animation(Motion.settle, value: store.profile.picture)
                    .accessibilityElement()
                    .accessibilityLabel("Your picture: \(store.profile.photo == nil ? store.profile.picture.title : "your photo")")
                    .accessibilityIdentifier("profilePicture")

                usernameCard
                pictureCard
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .entrance(0)
        .rootScreen()
        .onAppear { name = store.profile.name }
        // Signing in or out can bring another name.
        .onChange(of: store.profile.name) { _, new in name = new }
        .onChange(of: editingName) { _, editing in if !editing { saveName() } }
        .onDisappear(perform: saveName)
        .task(id: picked) { await usePicked() }
        .sensoryFeedback(.selection, trigger: store.profile.pictureID) { _, _ in hapticsOn }
        .sensoryFeedback(.success, trigger: store.profile.photo) { _, new in hapticsOn && new != nil }
        .alert("Couldn\u{2019}t use that photo", isPresented: $photoFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try another one.")
        }
    }

    // MARK: Username

    private var usernameCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Username").font(Typo.section).foregroundStyle(Palette.sage900)
            HStack(spacing: 8) {
                TextField("", text: $name, prompt: Text("Username").foregroundStyle(Palette.ink2.opacity(0.75)))
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($editingName)
                    .onSubmit(saveName)
                    .onChange(of: name) { _, typed in
                        if typed.count > PlayerProfile.nameLimit { name = String(typed.prefix(PlayerProfile.nameLimit)) }
                    }
                    .accessibilityLabel("Username")
                    .accessibilityIdentifier("username")
                if editingName {
                    Text("\(name.count)/\(PlayerProfile.nameLimit)")
                        .font(.footnote).monospacedDigit().foregroundStyle(Palette.ink2)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "pencil").foregroundStyle(Palette.ink2).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.field))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(editingName ? Palette.sage400 : Palette.hairline, lineWidth: editingName ? 1.5 : 1))
            .contentShape(Rectangle())
            .onTapGesture { editingName = true }
            Text("Other players see this name.").font(.footnote).foregroundStyle(Palette.ink2)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    /// An empty field goes back to the name there was.
    private func saveName() {
        if name != store.profile.name { store.rename(name) }
        name = store.profile.name
    }

    // MARK: Picture

    private var pictureCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Picture").font(Typo.section).foregroundStyle(Palette.sage900)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 14) {
                photoTile
                ForEach(ProfilePicture.allCases) { picture in
                    let on = store.profile.photo == nil && store.profile.picture == picture
                    Button {
                        editingName = false
                        store.choose(picture)
                    } label: {
                        PictureTile(selected: on) { Image(picture.asset).resizable().scaledToFill() }
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel(picture.title)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("picture-\(picture.rawValue)")
                }
            }
            Text("Your own photo is shown only to you.").font(.footnote).foregroundStyle(Palette.ink2)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    /// With `-uiTestPhoto` a plain button with a photo of its own: tests cannot use the system's picker.
    @ViewBuilder private var photoTile: some View {
        let own = store.profile.photo
        Group {
            if ProcessInfo.processInfo.arguments.contains("-uiTestPhoto") {
                Button { Task { await use(ProfilePhoto.sample) } } label: { photoLabel(own) }
            } else {
                PhotosPicker(selection: $picked, matching: .images) { photoLabel(own) }
            }
        }
        .buttonStyle(.pressable)
        .disabled(loadingPhoto)
        .accessibilityLabel(own == nil ? "Choose a photo" : "Your photo. Choose another one")
        .accessibilityAddTraits(own == nil ? [] : .isSelected)
        .accessibilityIdentifier("picture-photo")
    }

    private func photoLabel(_ own: Data?) -> some View {
        PictureTile(selected: own != nil) {
            if let own, let image = ProfilePhoto.image(own) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Palette.sageTint
                    if loadingPhoto {
                        ProgressView()
                    } else {
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(Palette.sage700)
                    }
                }
            }
        }
    }

    private func usePicked() async {
        guard let item = picked else { return }
        loadingPhoto = true
        let data = try? await item.loadTransferable(type: Data.self)
        // Another photo was picked, or the screen is gone.
        guard !Task.isCancelled else { return loadingPhoto = false }
        await use(data)
        loadingPhoto = false
        picked = nil
    }

    private func use(_ data: Data?) async {
        let small = await Task.detached { data.flatMap(ProfilePhoto.shrink) }.value
        if let small, store.usePhoto(small) { return }
        photoFailed = true
    }
}

/// A round picture to choose, with a check mark when it is the one.
private struct PictureTile<Picture: View>: View {
    let selected: Bool
    @ViewBuilder let picture: Picture

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { picture }
            .clipShape(Circle())
            .padding(3)
            .overlay {
                Circle().strokeBorder(selected ? Palette.sage600 : Palette.hairline, lineWidth: selected ? 3 : 1)
            }
            .overlay(alignment: .bottomTrailing) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Palette.sage600))
                        .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                }
            }
            .contentShape(Circle())
    }
}
