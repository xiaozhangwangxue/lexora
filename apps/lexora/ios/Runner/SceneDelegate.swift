import AVFoundation
import Flutter
import SwiftUI
import UIKit

/// iOS keeps Lexora's dictionary, learning, and document engines shared with
/// the other platforms, while the window chrome and navigation are native.
/// This gives iPhone and iPad real SwiftUI materials, accessibility behavior,
/// and Liquid Glass without duplicating the mature cross-platform features.
class SceneDelegate: FlutterSceneDelegate {
  private var navigationModel: LexoraIOSNavigationModel?
  private var audioBridge: LexoraIOSAudioPlayerBridge?

  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)

    guard
      let window,
      let flutterController = window.rootViewController as? FlutterViewController
    else { return }

    flutterController.view.backgroundColor = .clear
    let channel = FlutterMethodChannel(
      name: "lexora/native-navigation",
      binaryMessenger: flutterController.binaryMessenger
    )
    let navigation = LexoraIOSNavigationModel(channel: channel)
    navigationModel = navigation

    let audioChannel = FlutterMethodChannel(
      name: "lexora/audio-player",
      binaryMessenger: flutterController.binaryMessenger
    )
    audioBridge = LexoraIOSAudioPlayerBridge(channel: audioChannel)

    let host = UIHostingController(
      rootView: LexoraIOSRootView(
        flutterController: flutterController,
        navigation: navigation
      )
    )
    host.view.backgroundColor = .clear
    window.rootViewController = host
    window.makeKeyAndVisible()
  }
}

private final class LexoraIOSNavigationModel: ObservableObject {
  @Published var selectedPage = 0
  @Published var navigationVisible = false

  private let channel: FlutterMethodChannel
  private var lastWordsTap = Date.distantPast

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "isAvailable":
        result(true)
      case "pageChanged":
        if let page = call.arguments as? Int, (0...5).contains(page) {
          DispatchQueue.main.async { self?.selectedPage = page }
        }
        result(nil)
      case "navigationVisibility":
        if let visible = call.arguments as? Bool {
          DispatchQueue.main.async {
            withAnimation(.timingCurve(0.2, 0.82, 0.2, 1, duration: 0.20)) {
              self?.navigationVisible = visible
            }
          }
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func select(_ page: Int, reduceMotion: Bool) {
    let now = Date()
    if page == selectedPage {
      if page == 0, now.timeIntervalSince(lastWordsTap) <= 0.45 {
        channel.invokeMethod("resetSearch", arguments: nil)
        lastWordsTap = .distantPast
      } else if page == 0 {
        lastWordsTap = now
      }
      return
    }

    lastWordsTap = page == 0 ? now : .distantPast
    let update = { self.selectedPage = page }
    if reduceMotion {
      update()
    } else {
      withAnimation(.timingCurve(0.2, 0.82, 0.2, 1, duration: 0.18), update)
    }
    UISelectionFeedbackGenerator().selectionChanged()
    channel.invokeMethod("selectPage", arguments: page)
  }
}

private struct FlutterControllerContainer: UIViewControllerRepresentable {
  let controller: FlutterViewController

  func makeUIViewController(context: Context) -> FlutterViewController {
    controller
  }

  func updateUIViewController(
    _ uiViewController: FlutterViewController,
    context: Context
  ) {}
}

private struct LexoraIOSRootView: View {
  let flutterController: FlutterViewController

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.colorScheme) private var colorScheme
  @StateObject private var navigation: LexoraIOSNavigationModel

  init(
    flutterController: FlutterViewController,
    navigation: LexoraIOSNavigationModel
  ) {
    self.flutterController = flutterController
    _navigation = StateObject(wrappedValue: navigation)
  }

  private static let brandBlueLight = Color(red: 0.141, green: 0.267, blue: 0.784)
  private static let brandBlueDark = Color(red: 0.65, green: 0.78, blue: 1.0)
  private static let brandMint = Color(red: 0.086, green: 0.722, blue: 0.604)

  private var brandBlue: Color {
    colorScheme == .dark ? Self.brandBlueDark : Self.brandBlueLight
  }

  var body: some View {
    Group {
      if horizontalSizeClass == .regular {
        HStack(spacing: 0) {
          if navigation.navigationVisible {
            nativeSidebar
              .frame(width: 232)
              .padding(.leading, 10)
              .padding(.vertical, 10)
              .transition(.move(edge: .leading).combined(with: .opacity))
          }
          flutterContent
        }
      } else {
        flutterContent.safeAreaInset(edge: .bottom, spacing: 0) {
          if navigation.navigationVisible {
            nativeBottomBar
              .transition(.move(edge: .bottom).combined(with: .opacity))
          }
        }
      }
    }
    .background {
      ZStack {
        Color(uiColor: .systemGroupedBackground)
        RadialGradient(
          colors: [Self.brandBlueLight.opacity(colorScheme == .dark ? 0.24 : 0.14), .clear],
          center: .topLeading,
          startRadius: 16,
          endRadius: 420
        )
        RadialGradient(
          colors: [Self.brandMint.opacity(0.10), .clear],
          center: .bottomTrailing,
          startRadius: 12,
          endRadius: 360
        )
      }
      .ignoresSafeArea()
    }
  }

  private var flutterContent: some View {
    FlutterControllerContainer(controller: flutterController)
      .background(Color.clear)
  }

  private var nativeSidebar: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 11) {
        Image(systemName: "character.book.closed.fill")
          .font(.system(size: 19, weight: .semibold))
          .foregroundStyle(brandBlue)
          .frame(width: 38, height: 38)
          .modifier(LexoraGlassChipModifier(cornerRadius: 12))
        VStack(alignment: .leading, spacing: 1) {
          Text("Lexora")
            .font(.system(size: 19, weight: .bold, design: .rounded))
          Text(localized("词典 · 词汇书", "Dictionary & Books"))
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.secondary)
        }
      }
      .padding(.horizontal, 10)
      .padding(.top, 16)
      .padding(.bottom, 14)

      ForEach(Array(items.enumerated()), id: \.offset) { index, item in
        navigationButton(index: index, item: item, compact: false)
      }

      Spacer(minLength: 12)

      Text("Lexora · Liquid Glass")
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }
    .padding(.horizontal, 10)
    .modifier(LexoraGlassSidebarModifier())
  }

  private var nativeBottomBar: some View {
    Group {
      if #available(iOS 26.0, *) {
        GlassEffectContainer(spacing: 8) {
          bottomBarItems
        }
      } else {
        bottomBarItems
      }
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 6)
    .modifier(LexoraGlassBarModifier())
    .padding(.horizontal, 10)
    .padding(.top, 4)
    .padding(.bottom, 2)
  }

  private var bottomBarItems: some View {
    HStack(spacing: 2) {
      ForEach(Array(items.enumerated()), id: \.offset) { index, item in
        navigationButton(index: index, item: item, compact: true)
      }
    }
  }

  @ViewBuilder
  private func navigationButton(
    index: Int,
    item: LexoraIOSNavigationItem,
    compact: Bool
  ) -> some View {
    let selected = navigation.selectedPage == index
    Button {
      navigation.select(index, reduceMotion: reduceMotion)
    } label: {
      if compact {
        VStack(spacing: 3) {
          Image(systemName: selected ? item.selectedSymbol : item.symbol)
            .font(.system(size: 17, weight: selected ? .semibold : .regular))
          Text(localized(item.zh, item.en))
            .font(.system(size: 9.5, weight: selected ? .semibold : .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 48)
        .contentShape(Capsule())
      } else {
        HStack(spacing: 12) {
          Image(systemName: selected ? item.selectedSymbol : item.symbol)
            .font(.system(size: 16, weight: selected ? .semibold : .regular))
            .frame(width: 24)
          Text(localized(item.zh, item.en))
            .font(.system(size: 14, weight: selected ? .semibold : .medium))
            .lineLimit(1)
          Spacer()
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      }
    }
    .buttonStyle(.plain)
    .foregroundStyle(
      selected
        ? brandBlue
        : (colorScheme == .dark ? Color.white.opacity(0.76) : Color.secondary)
    )
    .background {
      if selected {
        let fillOpacity = colorScheme == .dark ? 0.22 : 0.14
        if #available(iOS 26.0, *) {
          if compact {
            Capsule()
              .fill(brandBlue.opacity(fillOpacity))
              .glassEffect(.regular.interactive(), in: Capsule())
              .transition(.opacity.combined(with: .scale(scale: 0.92)))
          } else {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
              .fill(brandBlue.opacity(fillOpacity))
              .glassEffect(
                .regular.interactive(),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
              )
              .transition(.opacity.combined(with: .scale(scale: 0.94)))
          }
        } else {
          RoundedRectangle(cornerRadius: compact ? 22 : 14, style: .continuous)
            .fill(brandBlue.opacity(fillOpacity))
            .overlay {
              RoundedRectangle(cornerRadius: compact ? 22 : 14, style: .continuous)
                .stroke(Color.white.opacity(colorScheme == .dark ? 0.24 : 0.45), lineWidth: 0.6)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.94)))
        }
      }
    }
    .accessibilityLabel(localized(item.zh, item.en))
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private var items: [LexoraIOSNavigationItem] {
    [
      .init(zh: "单词", en: "Words", symbol: "magnifyingglass", selectedSymbol: "text.magnifyingglass"),
      .init(zh: "词汇书", en: "Book", symbol: "book.closed", selectedSymbol: "book.closed.fill"),
      .init(zh: "生成", en: "Files", symbol: "doc.text", selectedSymbol: "doc.text.fill"),
      .init(zh: "历史", en: "History", symbol: "clock.arrow.circlepath", selectedSymbol: "clock.arrow.circlepath"),
      .init(zh: "学习", en: "Study", symbol: "graduationcap", selectedSymbol: "graduationcap.fill"),
      .init(zh: "设置", en: "Settings", symbol: "gearshape", selectedSymbol: "gearshape.fill"),
    ]
  }

  private func localized(_ zh: String, _ en: String) -> String {
    Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true ? zh : en
  }
}

private struct LexoraGlassBarModifier: ViewModifier {
  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 26.0, *) {
      content.glassEffect(
        .regular.interactive(),
        in: Capsule()
      )
    } else {
      content
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
          Capsule()
            .stroke(
              LinearGradient(
                colors: [Color.white.opacity(0.65), Color.primary.opacity(0.10)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              ),
              lineWidth: 0.75
            )
        }
        .shadow(color: Color.black.opacity(0.10), radius: 16, y: 6)
    }
  }
}

private struct LexoraGlassSidebarModifier: ViewModifier {
  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 26.0, *) {
      content.glassEffect(
        .regular,
        in: RoundedRectangle(cornerRadius: 22, style: .continuous)
      )
    } else {
      content
        .background(
          .ultraThinMaterial,
          in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay {
          RoundedRectangle(cornerRadius: 22, style: .continuous)
            .stroke(Color.white.opacity(0.45), lineWidth: 0.6)
        }
        .shadow(color: Color.black.opacity(0.08), radius: 18, y: 6)
    }
  }
}

private struct LexoraGlassChipModifier: ViewModifier {
  let cornerRadius: CGFloat

  @ViewBuilder
  func body(content: Content) -> some View {
    if #available(iOS 26.0, *) {
      content.glassEffect(
        .regular,
        in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
      )
    } else {
      content
        .background(
          .thinMaterial,
          in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        )
        .overlay {
          RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .stroke(Color.white.opacity(0.45), lineWidth: 0.5)
        }
    }
  }
}

private struct LexoraIOSNavigationItem {
  let zh: String
  let en: String
  let symbol: String
  let selectedSymbol: String
}

private final class LexoraIOSAudioPlayerBridge: NSObject, AVAudioPlayerDelegate {
  private var player: AVAudioPlayer?
  private var pendingResult: FlutterResult?

  init(channel: FlutterMethodChannel) {
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "playFile":
        guard
          let args = call.arguments as? [String: Any],
          let path = args["path"] as? String
        else {
          result(FlutterError(code: "invalid_args", message: "Missing audio path", details: nil))
          return
        }
        let rate = Float((args["rate"] as? NSNumber)?.doubleValue ?? 1.0)
        self.playFile(at: path, rate: rate, result: result)
      case "stop":
        self.stopCurrent()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func playFile(at path: String, rate: Float, result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      self.stopCurrent()
      do {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try session.setActive(true)
        let player = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: path))
        player.delegate = self
        player.enableRate = true
        player.rate = min(max(rate, 0.5), 2.0)
        player.prepareToPlay()
        self.player = player
        self.pendingResult = result
        if !player.play() {
          self.pendingResult = nil
          self.player = nil
          result(FlutterError(code: "play_failed", message: "AVAudioPlayer failed to start", details: nil))
        }
      } catch {
        result(FlutterError(code: "load_failed", message: error.localizedDescription, details: nil))
      }
    }
  }

  private func stopCurrent() {
    player?.stop()
    player = nil
    if let pending = pendingResult {
      pendingResult = nil
      pending(true)
    }
  }

  func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    if self.player === player {
      self.player = nil
    }
    if let pending = pendingResult {
      pendingResult = nil
      pending(flag)
    }
  }
}
