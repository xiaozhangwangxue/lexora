import AVFoundation
import Cocoa
import Darwin
import FlutterMacOS
import SwiftUI

class MainFlutterWindow: NSWindow {
  private var audioBridge: LexoraAudioPlayerBridge?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    flutterViewController.backgroundColor = .clear
    RegisterGeneratedPlugins(registry: flutterViewController)

    let audioChannel = FlutterMethodChannel(
      name: "lexora/audio-player",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    audioBridge = LexoraAudioPlayerBridge(channel: audioChannel)

    title = "Lexora"
    titleVisibility = .hidden
    backgroundColor = .windowBackgroundColor
    isOpaque = false
    titlebarAppearsTransparent = true
    styleMask.insert(.fullSizeContentView)
    minSize = NSSize(width: 980, height: 680)
    isMovableByWindowBackground = false
    acceptsMouseMovedEvents = true

    let nativeToolbar = NSToolbar(identifier: "LexoraToolbar")
    nativeToolbar.displayMode = .iconOnly
    nativeToolbar.showsBaselineSeparator = false
    toolbar = nativeToolbar
    toolbarStyle = .unifiedCompact

    let channel = FlutterMethodChannel(
      name: "lexora/native-navigation",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    let navigation = LexoraNavigationModel(channel: channel)
    let host = NSHostingController(
      rootView: LexoraNativeShell(
        flutterViewController: flutterViewController,
        navigation: navigation
      )
    )
    var windowFrame = frame
    windowFrame.size.width = max(windowFrame.size.width, minSize.width)
    windowFrame.size.height = max(windowFrame.size.height, minSize.height)
    contentViewController = host
    setFrame(windowFrame, display: true)

    super.awakeFromNib()
  }
}

private final class LexoraNavigationModel: ObservableObject {
  @Published var selectedPage = 0
  @Published var customization: LexoraCustomization?
  private let channel: FlutterMethodChannel
  private var customizationResult: FlutterResult?
  private var lastSearchTap = Date.distantPast

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "isAvailable":
        result(true)
      case "pageChanged":
        if let page = call.arguments as? Int {
          DispatchQueue.main.async { self?.selectedPage = page }
        }
        result(nil)
      case "prepareMacInstaller":
        guard let path = call.arguments as? String else {
          result(FlutterError(code: "invalid_installer_path", message: "The installer path is missing.", details: nil))
          return
        }
        do {
          try Self.prepareMacInstaller(at: path)
          result(nil)
        } catch {
          result(FlutterError(code: "prepare_installer_failed", message: error.localizedDescription, details: path))
        }
      case "openMacInstaller":
        guard let path = call.arguments as? String else {
          result(FlutterError(code: "invalid_installer_path", message: "The installer path is missing.", details: nil))
          return
        }
        let opened = NSWorkspace.shared.open(URL(fileURLWithPath: path))
        result(opened)
      case "showCustomization":
        guard
          let arguments = call.arguments as? [String: Any],
          let customization = LexoraCustomization(arguments: arguments)
        else {
          result(
            FlutterError(
              code: "invalid_customization",
              message: "Lexora received invalid document settings.",
              details: nil
            )
          )
          return
        }
        DispatchQueue.main.async {
          self?.customizationResult = result
          self?.customization = customization
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func prepareMacInstaller(at path: String) throws {
    let timestamp = String(Int(Date().timeIntervalSince1970), radix: 16)
    let quarantine = "0081;\(timestamp);Lexora;"
    let data = Data(quarantine.utf8)
    let status = data.withUnsafeBytes { bytes in
      path.withCString { pathPointer in
        "com.apple.quarantine".withCString { namePointer in
          setxattr(pathPointer, namePointer, bytes.baseAddress, data.count, 0, 0)
        }
      }
    }
    guard status == 0 else {
      let code = errno
      let message = String(cString: strerror(code))
      throw NSError(
        domain: NSPOSIXErrorDomain,
        code: Int(code),
        userInfo: [NSLocalizedDescriptionKey: "The macOS installer could not be prepared: \(message)"]
      )
    }
  }

  func finishCustomization(_ value: LexoraCustomization?) {
    if let value {
      customizationResult?(value.dictionary)
    } else {
      customizationResult?(nil)
    }
    customizationResult = nil
    customization = nil
  }

  func select(_ page: Int) {
    let now = Date()
    if page == selectedPage {
      if page == 0 && now.timeIntervalSince(lastSearchTap) <= 0.45 {
        channel.invokeMethod("resetSearch", arguments: nil)
        lastSearchTap = .distantPast
      } else if page == 0 {
        lastSearchTap = now
      }
      return
    }
    lastSearchTap = page == 0 ? now : .distantPast
    withAnimation(.timingCurve(0.2, 0.82, 0.2, 1, duration: 0.18)) {
      selectedPage = page
    }
    channel.invokeMethod("selectPage", arguments: page)
  }
}

private struct FlutterControllerContainer: NSViewControllerRepresentable {
  let controller: FlutterViewController

  func makeNSViewController(context: Context) -> FlutterViewController {
    controller
  }

  func updateNSViewController(
    _ nsViewController: FlutterViewController,
    context: Context
  ) {}
}

private struct LexoraNativeShell: View {
  let flutterViewController: FlutterViewController
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme
  @StateObject private var navigation: LexoraNavigationModel
  @State private var prefersExpandedSidebar = true
  @State private var isLiveResizing = false

  init(
    flutterViewController: FlutterViewController,
    navigation: LexoraNavigationModel
  ) {
    self.flutterViewController = flutterViewController
    _navigation = StateObject(wrappedValue: navigation)
  }

  var body: some View {
    GeometryReader { proxy in
      let canExpand = proxy.size.width >= 850
      let expanded = canExpand && prefersExpandedSidebar
      let sidebarWidth: CGFloat = expanded ? 224 : 112
      HStack(spacing: 0) {
        nativeSidebar(expanded: expanded, canExpand: canExpand)
          .frame(width: sidebarWidth)
          .animation(
            isLiveResizing || reduceMotion
              ? nil
              : .timingCurve(0.2, 0.82, 0.2, 1, duration: 0.20),
            value: expanded
          )
        FlutterControllerContainer(controller: flutterViewController)
          .background(Color(nsColor: .windowBackgroundColor).opacity(0.46))
          .clipShape(Rectangle())
      }
      // Keep the native material alive during live resize. The minimum window
      // size now prevents pathological layouts without visually flattening the
      // Liquid Glass surface while the user drags an edge.
      .background(LexoraBackdrop())
      .overlay(alignment: .topLeading) {
        WindowChromeBridge(
          sidebarWidth: sidebarWidth,
          expanded: expanded,
          onLiveResizeChanged: { resizing in
            if isLiveResizing != resizing {
              isLiveResizing = resizing
            }
          }
        )
        .frame(width: 1, height: 1)
        .allowsHitTesting(false)
      }
    }
    .ignoresSafeArea(edges: .top)
    .sheet(item: $navigation.customization) { customization in
      LexoraCustomizationSheet(
        initial: customization,
        onCancel: { navigation.finishCustomization(nil) },
        onSave: { navigation.finishCustomization($0) }
      )
    }
  }

  @ViewBuilder
  private func nativeSidebar(expanded: Bool, canExpand: Bool) -> some View {
    let content = VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 10) {
        NativeAppMark()
        if expanded {
          Text("Lexora")
            .font(.system(size: 18, weight: .semibold, design: .rounded))
            .transition(
              reduceMotion
                ? .opacity
                : .opacity.combined(with: .move(edge: .leading))
            )
        }
      }
      .frame(maxWidth: .infinity, alignment: expanded ? .leading : .center)
      .frame(height: 48)
      .padding(.horizontal, expanded ? 10 : 0)
      .padding(.top, 42)
      .padding(.bottom, 16)

      if #available(macOS 26.0, *) {
        GlassEffectContainer(spacing: 6) {
          VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
              navigationButton(index: index, item: item, expanded: expanded)
            }
          }
        }
      } else {
        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
          navigationButton(index: index, item: item, expanded: expanded)
        }
      }

      Spacer(minLength: 12)

      if canExpand {
        Button {
          withAnimation(.timingCurve(0.2, 0.82, 0.2, 1, duration: 0.20)) {
            prefersExpandedSidebar.toggle()
          }
        } label: {
          HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal")
              .frame(width: 24)
            if expanded {
              Text(localized("收起边栏", "Collapse sidebar"))
            }
          }
          .frame(maxWidth: .infinity, alignment: expanded ? .leading : .center)
          .frame(height: 38)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
        .help(expanded ? localized("收起边栏", "Collapse sidebar") : localized("展开边栏", "Expand sidebar"))
      }

      Text(
        Bundle.main.object(forInfoDictionaryKey: "LexoraReleaseVersion") as? String
          ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
          ?? ""
      )
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity, alignment: expanded ? .leading : .center)
        .padding(.horizontal, expanded ? 15 : 0)
        .padding(.bottom, 14)
    }
    .padding(.horizontal, 12)
    .contentShape(Rectangle())
    .background {
      ZStack {
        LegacyVisualEffect(material: .sidebar)
        LinearGradient(
          colors: [
            Color.white.opacity(0.055),
            Color.accentColor.opacity(0.035),
            Color.black.opacity(0.025),
          ],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
      }
      .ignoresSafeArea()
    }
    .overlay(alignment: .trailing) {
      Rectangle()
        .fill(Color.primary.opacity(0.10))
        .frame(width: 0.5)
        .ignoresSafeArea()
    }

    content
  }

  @ViewBuilder
  private func navigationButton(
    index: Int,
    item: NavigationItem,
    expanded: Bool
  ) -> some View {
    let selected = navigation.selectedPage == index
    let isDark = colorScheme == .dark
    let activeTint = isDark
      ? Color(red: 0.65, green: 0.78, blue: 1.0)
      : Color(red: 0.141, green: 0.267, blue: 0.784)
    let inactiveTint = isDark ? Color.white.opacity(0.76) : Color.secondary
    let selectedFill = isDark
      ? Color(red: 0.48, green: 0.65, blue: 1.0).opacity(0.22)
      : Color(red: 0.141, green: 0.267, blue: 0.784).opacity(0.11)
    let button = Button {
      navigation.select(index)
    } label: {
      HStack(spacing: 12) {
        Image(systemName: selected ? item.selectedSymbol : item.symbol)
          .font(.system(size: 16, weight: selected ? .semibold : .regular))
          .frame(width: 24)
        if expanded {
          Text(localized(item.zh, item.en))
            .font(.system(size: 13.5, weight: selected ? .semibold : .medium))
            .lineLimit(1)
            .transition(
              reduceMotion
                ? .opacity
                : .opacity.combined(with: .move(edge: .leading))
            )
        }
      }
      .foregroundStyle(selected ? activeTint : inactiveTint)
      .frame(maxWidth: .infinity, alignment: expanded ? .leading : .center)
      .frame(height: 42)
      .padding(.horizontal, expanded ? 12 : 0)
      .background(
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(selected ? selectedFill : Color.clear)
      )
      .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    .buttonStyle(.plain)
    .help(localized(item.zh, item.en))
    if #available(macOS 26.0, *), selected {
      button.glassEffect(
        .regular.interactive(),
        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
      )
    } else {
      button
    }
  }

  private var items: [NavigationItem] {
    [
      NavigationItem(zh: "单词", en: "Words", symbol: "magnifyingglass", selectedSymbol: "text.magnifyingglass"),
      NavigationItem(zh: "词汇书", en: "Vocabulary Book", symbol: "book.closed", selectedSymbol: "book.closed.fill"),
      NavigationItem(zh: "生成记录", en: "Generated", symbol: "doc.text", selectedSymbol: "doc.text.fill"),
      NavigationItem(zh: "历史", en: "History", symbol: "clock.arrow.circlepath", selectedSymbol: "clock.arrow.circlepath"),
      NavigationItem(zh: "学习 Beta", en: "Study Beta", symbol: "graduationcap", selectedSymbol: "graduationcap.fill"),
      NavigationItem(zh: "设置", en: "Settings", symbol: "gearshape", selectedSymbol: "gearshape.fill"),
    ]
  }

  private func localized(_ zh: String, _ en: String) -> String {
    Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true ? zh : en
  }
}

private struct LexoraCustomization: Identifiable {
  let id = UUID()
  var format: String
  var pageSize: String
  var preset: String
  var exampleAmount: String
  var smartReorder: Bool
  var minimalMode: Bool
  var word: Double
  var phonetic: Double
  var definition: Double
  var related: Double
  var example: Double
  var phrase: Double

  init?(arguments: [String: Any]) {
    guard
      let format = arguments["format"] as? String,
      let pageSize = arguments["pageSize"] as? String,
      let preset = arguments["preset"] as? String,
      let exampleAmount = arguments["exampleAmount"] as? String,
      let smartReorder = arguments["smartReorder"] as? Bool,
      let minimalMode = arguments["minimalMode"] as? Bool,
      let word = (arguments["word"] as? NSNumber)?.doubleValue,
      let phonetic = (arguments["phonetic"] as? NSNumber)?.doubleValue,
      let definition = (arguments["definition"] as? NSNumber)?.doubleValue,
      let related = (arguments["related"] as? NSNumber)?.doubleValue,
      let example = (arguments["example"] as? NSNumber)?.doubleValue,
      let phrase = (arguments["phrase"] as? NSNumber)?.doubleValue
    else { return nil }
    self.format = format
    self.pageSize = pageSize
    self.preset = preset
    self.exampleAmount = exampleAmount
    self.smartReorder = smartReorder
    self.minimalMode = minimalMode
    self.word = word
    self.phonetic = phonetic
    self.definition = definition
    self.related = related
    self.example = example
    self.phrase = phrase
  }

  var dictionary: [String: Any] {
    [
      "format": format,
      "pageSize": pageSize,
      "preset": preset,
      "exampleAmount": exampleAmount,
      "smartReorder": smartReorder,
      "minimalMode": minimalMode,
      "word": word,
      "phonetic": phonetic,
      "definition": definition,
      "related": related,
      "example": example,
      "phrase": phrase,
    ]
  }
}

private struct LexoraCustomizationSheet: View {
  @State private var draft: LexoraCustomization
  let onCancel: () -> Void
  let onSave: (LexoraCustomization) -> Void

  init(
    initial: LexoraCustomization,
    onCancel: @escaping () -> Void,
    onSave: @escaping (LexoraCustomization) -> Void
  ) {
    _draft = State(initialValue: initial)
    self.onCancel = onCancel
    self.onSave = onSave
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        Image(systemName: "textformat.size")
          .font(.system(size: 18, weight: .semibold))
          .foregroundStyle(Color.accentColor)
          .frame(width: 38, height: 38)
          .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        VStack(alignment: .leading, spacing: 2) {
          Text(localized("文档自定义", "Document customization"))
            .font(.title2.weight(.bold))
          Text(localized("调整下一份词汇书的格式、纸张与字号", "Format, paper, and typography for your next book"))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        Spacer()
      }
      .padding(20)

      Divider()

      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          settingGroup(localized("导出格式", "Export format")) {
            Picker("", selection: $draft.format) {
              Text("PDF").tag("pdf")
              Text("EPUB").tag("epub")
              Text("DOCX").tag("docx")
              Text(localized("分页图片", "Images")).tag("images")
              Text(localized("长图", "Long image")).tag("longImage")
            }
            .labelsHidden()
            .pickerStyle(.segmented)
          }

          HStack(alignment: .top, spacing: 14) {
            settingGroup(localized("纸张尺寸", "Paper size")) {
              Picker("", selection: $draft.pageSize) {
                Text("A4").tag("a4")
                Text("A5").tag("a5")
                Text("B5").tag("b5")
              }
              .labelsHidden()
              .pickerStyle(.segmented)
            }
            settingGroup(localized("字号预设", "Font preset")) {
              Picker("", selection: $draft.preset) {
                Text(localized("小", "Small")).tag("small")
                Text(localized("中", "Medium")).tag("medium")
                Text(localized("大", "Large")).tag("large")
              }
              .labelsHidden()
              .pickerStyle(.segmented)
              .onChange(of: draft.preset) { applyPreset($0) }
            }
          }

          HStack {
            Toggle(localized("智能调整顺序", "Smart reorder"), isOn: $draft.smartReorder)
            Spacer()
            Text(localized("只调整顺序，智能平衡长短词条以减少留白", "Balances entry lengths to reduce empty space"))
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          .padding(12)
          .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

          Toggle(isOn: $draft.minimalMode) {
            VStack(alignment: .leading, spacing: 2) {
              Text(localized("极简模式", "Minimal mode"))
                .font(.headline)
              Text(localized("仅保留单词和约 5 个核心汉译，每个词条最多约四行", "Keep only the word and about five core Chinese meanings"))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }
          .padding(12)
          .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

          Text(localized("生成字体预览", "Typography preview"))
            .font(.headline)
          documentPreview

          Text(localized("精细字号", "Fine typography"))
            .font(.headline)
          sliderCollection

          settingGroup(localized("例句", "Examples")) {
            Picker("", selection: $draft.exampleAmount) {
              Text(localized("不添加", "None")).tag("none")
              Text(localized("1 句", "1 sentence")).tag("one")
              Text(localized("2–3 句", "2–3 sentences")).tag("upToThree")
            }
            .labelsHidden()
            .pickerStyle(.segmented)
          }
        }
        .padding(20)
      }

      Divider()
      HStack {
        Spacer()
        Button(localized("取消", "Cancel"), action: onCancel)
          .keyboardShortcut(.cancelAction)
        Button(localized("保存调整", "Save changes")) { onSave(draft) }
          .keyboardShortcut(.defaultAction)
          .buttonStyle(.borderedProminent)
      }
      .padding(16)
    }
    .frame(width: 700, height: 760)
    .background(LexoraBackdrop())
  }

  @ViewBuilder
  private var documentPreview: some View {
    let preview = VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .firstTextBaseline) {
        Text("vocabulary")
          .font(.system(size: min(max(draft.word, 10), 26), weight: .bold, design: .rounded))
        Spacer()
        if !draft.minimalMode {
          Text("B1–B2   freq 72.4")
            .font(.system(size: min(max(draft.related, 8), 13), weight: .medium))
            .foregroundStyle(.secondary)
        }
      }
      if !draft.minimalMode {
        Text("US /voʊˈkæbjələri/   UK /vəˈkæbjələri/")
          .font(.system(size: min(max(draft.phonetic, 8), 15)))
          .foregroundStyle(.secondary)
        Text("The words used in a language or by a particular person.")
          .font(.system(size: min(max(draft.definition, 8), 15)))
      }
      Text(draft.minimalMode ? "词汇；词汇量；用词；术语；字汇" : "词汇；词汇量；某人或某一领域所使用的全部词语。")
        .font(.system(size: min(max(draft.definition, 8), 15), weight: .semibold))
        .foregroundStyle(Color.accentColor)
        .lineLimit(draft.minimalMode ? 3 : 4)
      if !draft.minimalMode {
        Text(localized("近义词：lexicon · terminology", "Synonyms: lexicon · terminology"))
          .font(.system(size: min(max(draft.related, 8), 13)))
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)

    if #available(macOS 26.0, *) {
      GlassEffectContainer(spacing: 8) {
        preview.glassEffect(
          .clear,
          in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
      }
    } else {
      preview.background(
        .ultraThinMaterial,
        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
      )
    }
  }

  @ViewBuilder
  private var sliderCollection: some View {
    let rows = VStack(spacing: 8) {
      sliderRow(localized("单词标题", "Word title"), value: binding(\.word), range: 6...30)
      sliderRow(localized("英美音标", "Phonetics"), value: binding(\.phonetic), range: 6...18)
      sliderRow(localized("中英文释义", "Definitions"), value: binding(\.definition), range: 6...18)
      sliderRow(localized("近义词与反义词", "Related words"), value: binding(\.related), range: 6...16)
      sliderRow(localized("双语例句", "Examples"), value: binding(\.example), range: 6...16)
      sliderRow(localized("短语与涵义", "Phrases"), value: binding(\.phrase), range: 6...16)
    }
    if #available(macOS 26.0, *) {
      GlassEffectContainer(spacing: 8) {
        rows
          .padding(10)
          .glassEffect(
            .clear.interactive(),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
          )
      }
    } else {
      rows
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
  }

  private func sliderRow(
    _ title: String,
    value: Binding<Double>,
    range: ClosedRange<Double>
  ) -> some View {
    HStack(spacing: 12) {
      Text(title)
        .font(.system(size: 12.5, weight: .medium))
        .frame(width: 116, alignment: .leading)
      Slider(value: value, in: range, step: 0.5)
      Text(String(format: "%.1f pt", value.wrappedValue))
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .frame(width: 54, alignment: .trailing)
    }
    .frame(height: 35)
  }

  private func binding(
    _ keyPath: WritableKeyPath<LexoraCustomization, Double>
  ) -> Binding<Double> {
    Binding(
      get: { draft[keyPath: keyPath] },
      set: { draft[keyPath: keyPath] = $0 }
    )
  }

  private func settingGroup<Content: View>(
    _ title: String,
    @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.headline)
      content()
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func applyPreset(_ preset: String) {
    switch preset {
    case "small":
      draft.word = 12; draft.phonetic = 7.4; draft.definition = 7.4
      draft.related = 6.4; draft.example = 6.4; draft.phrase = 6.4
    case "large":
      draft.word = 21.24; draft.phonetic = 12.78; draft.definition = 12.354
      draft.related = 10.224; draft.example = 10.224; draft.phrase = 10.224
    default:
      draft.word = 18; draft.phonetic = 9; draft.definition = 8.7
      draft.related = 7.2; draft.example = 7.2; draft.phrase = 7.2
    }
  }

  private func localized(_ zh: String, _ en: String) -> String {
    Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true ? zh : en
  }
}

private struct NavigationItem {
  let zh: String
  let en: String
  let symbol: String
  let selectedSymbol: String
}

private final class LexoraAudioPlayerBridge: NSObject, AVAudioPlayerDelegate {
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

private struct NativeAppMark: View {
  private var mark: some View {
    Image(nsImage: NSApp.applicationIconImage)
      .resizable()
      .scaledToFit()
      .frame(width: 36, height: 36)
      .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
      .frame(width: 46, height: 46)
  }

  var body: some View {
    if #available(macOS 26.0, *) {
      mark.glassEffect(
        .clear,
        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
      )
    } else {
      mark.background(
        .ultraThinMaterial,
        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
      )
    }
  }
}

private struct LexoraBackdrop: View {
  private static let brandBlue = Color(red: 0.141, green: 0.267, blue: 0.784)
  private static let brandMint = Color(red: 0.086, green: 0.722, blue: 0.604)

  var body: some View {
    ZStack {
      LegacyVisualEffect(material: .underWindowBackground)
        .ignoresSafeArea()
      RadialGradient(
        colors: [Self.brandBlue.opacity(0.13), .clear],
        center: .topLeading,
        startRadius: 20,
        endRadius: 520
      )
      .ignoresSafeArea()
      RadialGradient(
        colors: [Self.brandMint.opacity(0.09), .clear],
        center: .bottomTrailing,
        startRadius: 20,
        endRadius: 460
      )
      .ignoresSafeArea()
      LinearGradient(
        colors: [
          Color.white.opacity(0.06),
          Color(nsColor: .windowBackgroundColor).opacity(0.42),
          Self.brandBlue.opacity(0.04),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
      .ignoresSafeArea()
    }
  }
}

private struct WindowChromeBridge: NSViewRepresentable {
  let sidebarWidth: CGFloat
  let expanded: Bool
  let onLiveResizeChanged: (Bool) -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(onLiveResizeChanged: onLiveResizeChanged)
  }

  func makeNSView(context: Context) -> NSView {
    let view = NSView(frame: .zero)
    DispatchQueue.main.async {
      context.coordinator.update(
        view: view,
        sidebarWidth: sidebarWidth,
        expanded: expanded,
        onLiveResizeChanged: onLiveResizeChanged
      )
    }
    return view
  }

  func updateNSView(_ nsView: NSView, context: Context) {
    DispatchQueue.main.async {
      context.coordinator.update(
        view: nsView,
        sidebarWidth: sidebarWidth,
        expanded: expanded,
        onLiveResizeChanged: onLiveResizeChanged
      )
    }
  }

  static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
    coordinator.detach()
  }

  final class Coordinator {
    private weak var window: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private var onLiveResizeChanged: (Bool) -> Void

    init(onLiveResizeChanged: @escaping (Bool) -> Void) {
      self.onLiveResizeChanged = onLiveResizeChanged
    }

    func update(
      view: NSView,
      sidebarWidth: CGFloat,
      expanded: Bool,
      onLiveResizeChanged: @escaping (Bool) -> Void
    ) {
      self.onLiveResizeChanged = onLiveResizeChanged
      if window !== view.window {
        attach(to: view.window)
      }
      positionTrafficLights(sidebarWidth: sidebarWidth, expanded: expanded)
    }

    func detach() {
      for observer in observers {
        NotificationCenter.default.removeObserver(observer)
      }
      observers.removeAll()
      window = nil
    }

    private func attach(to window: NSWindow?) {
      detach()
      guard let window else { return }
      self.window = window
      observers.append(
        NotificationCenter.default.addObserver(
          forName: NSWindow.willStartLiveResizeNotification,
          object: window,
          queue: .main
        ) { [weak self] _ in
          self?.onLiveResizeChanged(true)
        }
      )
      observers.append(
        NotificationCenter.default.addObserver(
          forName: NSWindow.didEndLiveResizeNotification,
          object: window,
          queue: .main
        ) { [weak self] _ in
          self?.onLiveResizeChanged(false)
        }
      )
    }

    private func positionTrafficLights(
      sidebarWidth: CGFloat,
      expanded: Bool
    ) {
      guard let window else { return }
      let buttons = [
        window.standardWindowButton(.closeButton),
        window.standardWindowButton(.miniaturizeButton),
        window.standardWindowButton(.zoomButton),
      ].compactMap { $0 }
      guard
        let firstSuperview = buttons.first?.superview,
        buttons.allSatisfy({ $0.superview === firstSuperview })
      else { return }
      let minimumX = buttons.map(\.frame.minX).min() ?? 0
      let maximumX = buttons.map(\.frame.maxX).max() ?? 0
      let groupWidth = maximumX - minimumX
      let targetX = expanded ? 14 : max(10, (sidebarWidth - groupWidth) / 2)
      let delta = targetX - minimumX
      guard abs(delta) > 0.5 else { return }
      for button in buttons {
        button.setFrameOrigin(
          NSPoint(x: button.frame.origin.x + delta, y: button.frame.origin.y)
        )
      }
    }
  }
}

private struct LegacyVisualEffect: NSViewRepresentable {
  let material: NSVisualEffectView.Material

  func makeNSView(context: Context) -> NSVisualEffectView {
    let view = NSVisualEffectView()
    view.material = material
    view.blendingMode = .behindWindow
    view.state = .active
    return view
  }

  func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
