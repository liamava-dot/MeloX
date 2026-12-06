import Nuke
import NukeUI
import SwiftUI

struct ArtworkImage: View {
    let url: URL?
    var cornerRadius: CGFloat = 10
    var aspectRatio: CGFloat = 1
    var keepsPreviousImage = false

    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @State private var previousImage: Image? = nil

    var body: some View {
        GeometryReader { proxy in
            let request = imageRequest(for: proxy.size)
            LazyImage(
                request: request,
                transaction: Transaction(animation: imageLoadAnimation)
            ) { state in
                content(
                    image: state.image ?? previousImage,
                    hasError: state.error != nil
                )
                .frame(
                    width: proxy.size.width,
                    height: proxy.size.height
                )
            }
            .onCompletion { result in
                guard keepsPreviousImage, case .success(let response) = result else {
                    return
                }
                previousImage = Image(uiImage: response.image)
            }
            .onDisappear(.lowerPriority)
            // LazyImage does not observe changes to a request's thumbnail options.
            .id(request?.thumbnail)
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
        .clipShape(.rect(cornerRadius: cornerRadius))
        .accessibilityHidden(true)
    }

    private func imageRequest(for size: CGSize) -> ImageRequest? {
        guard let url,
              size.width.isFinite, size.width > 0,
              size.height.isFinite, size.height > 0 else {
            return nil
        }

        // Reuse requests across small size changes during layout animations.
        let sizeStep: CGFloat = 16
        var request = ImageRequest(url: url)
        request.thumbnail = ImageRequest.ThumbnailOptions(
            size: CGSize(
                width: ceil(size.width / sizeStep) * sizeStep,
                height: ceil(size.height / sizeStep) * sizeStep
            ),
            contentMode: .aspectFill
        )
        return request
    }

    private var imageLoadAnimation: Animation? {
        guard !accessibilityReduceMotion, !keepsPreviousImage else { return nil }
        return .easeOut(duration: 0.18)
    }

    @ViewBuilder
    private func content(image: Image?, hasError: Bool) -> some View {
        if let image {
            image
                .resizable()
                .scaledToFill()
                .transition(.opacity)
        } else if url == nil || hasError {
            placeholder
        } else {
            ZStack {
                Color.secondary.opacity(0.12)
                ProgressView()
            }
        }
    }

    private var placeholder: some View {
        ZStack {
            Color.secondary.opacity(0.12)
            Image(systemName: "music.note")
                .font(.title2)
                .foregroundStyle(.secondary)
        }
    }
}
