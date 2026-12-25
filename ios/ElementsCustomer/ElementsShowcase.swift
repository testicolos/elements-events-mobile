import AVKit
import CoreText
import SwiftUI

/// The showcase opens without a session or a network request. Only its explicit
/// website links leave the app, independently of the authenticated checkout.
struct ElementsShowcase: View {
    let arabic: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    @State private var showingServices = false
    @State private var selected: Service?
    @State private var showingReel = false
    @State private var player: AVPlayer?

    private let background = Color(red: 0.043, green: 0.039, blue: 0.051)
    private let accent = Color(red: 1, green: 0.29, blue: 0.31)
    private static let registerFonts: Void = {
        for name in ["syncopate_bold", "cairo_bold", "cairo_regular"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: "ShowcaseMedia") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }()

    init(arabic: Bool) {
        self.arabic = arabic
        _ = Self.registerFonts
    }

    var body: some View {
        GeometryReader { proxy in
            let width = min(640, proxy.size.width)
            let inset = width * 0.054
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    hero(width: width)
                    HStack {
                        heading(servicesTitle)
                        Spacer(minLength: 8)
                        Button {
                            selected = nil
                            showingServices = true
                        } label: {
                            HStack(spacing: 5) {
                                Text(arabic ? "عرض الكل" : "View all")
                                Image(systemName: "chevron.forward").font(.caption.bold())
                            }
                            .font(font(14)).foregroundStyle(accent).frame(minHeight: 44)
                        }
                        .accessibilityLabel(arabic ? "عرض الكل" : "View all")
                        .accessibilityIdentifier("elements.all")
                    }
                    .padding(.horizontal, inset).padding(.bottom, 11)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 11) {
                            ForEach(services) { service in
                                card(service, height: width * 0.465)
                                    .frame(width: width * (typeSize.isAccessibilitySize ? 0.78 : 0.416))
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .contentMargins(.horizontal, inset, for: .scrollContent)
                    .scrollTargetBehavior(.viewAligned)

                    VStack(alignment: .leading, spacing: 12) {
                        Divider().padding(.vertical, 12)
                        heading(arabic ? "قصّتنا" : "Our story")
                        paragraph(arabic
                            ? "من الدوحة، نصمّم تفاصيل الحفل من إضاءة المسرح وزفّة العروسين إلى آخر أغنية في السهرة."
                            : "We’re the Doha team behind the stage lights, the wedding entrances and the last song of the night.")
                        websiteLink("story", arabic ? "تعرّف على إليمنتس" : "Meet Elements")
                            .accessibilityIdentifier("elements.story")
                        contact.padding(.top, 14)
                        websiteLink("", arabic ? "زيارة موقع إليمنتس" : "Visit elements.com.qa")
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("elements.website")
                    }
                    .padding(.horizontal, inset).padding(.top, 12).padding(.bottom, 21)
                }
                .frame(width: width)
            }
            .frame(maxWidth: .infinity)
        }
        .background(background)
        .buttonStyle(.plain)
        .sheet(isPresented: $showingServices) { serviceSheet }
        .fullScreenCover(isPresented: $showingReel) { reel }
    }

    private func font(_ size: CGFloat, bold: Bool = true) -> Font {
        if arabic { return .custom(bold ? "Cairo-Bold" : "Cairo-Regular", size: size) }
        return .system(size: size, weight: bold ? .bold : .regular)
    }

    private var rule: some View {
        Rectangle().fill(accent).frame(width: 24, height: 2).accessibilityHidden(true)
    }

    private func heading(_ title: String) -> some View {
        HStack(spacing: 10) {
            Text(title).font(font(22)).fixedSize(horizontal: false, vertical: true)
            rule
        }
        .accessibilityAddTraits(.isHeader)
    }

    private func paragraph(_ value: String) -> some View {
        Text(value).font(font(16, bold: false)).foregroundStyle(.white.opacity(0.8))
            .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
    }

    // Photo focal points are physical x positions, independent of UI direction.
    private func photo(_ name: String, focus: CGFloat) -> some View {
        GeometryReader { proxy in
            if let image = UIImage(named: "ShowcaseMedia/" + name) {
                let width = max(proxy.size.width, proxy.size.height * image.size.width / image.size.height)
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: width, height: proxy.size.height)
                    .offset(x: (proxy.size.width - width) * focus)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .clipped().accessibilityHidden(true)
    }

    private func hero(width: CGFloat) -> some View {
        let height = min(396, max(318, width * 0.97))
        let size = min(420, width) * (arabic ? 0.122 : 0.103)
        return VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                rule
                Text(arabic ? "الدوحة، قطر" : "DOHA, QATAR")
                    .font(font(arabic ? 14 : 11)).tracking(arabic ? 0 : 2.5)
                    .shadow(color: .black, radius: 4)
            }
            VStack(alignment: .leading, spacing: arabic ? -size * 0.45 : 0) {
                Text(arabic ? "خلف" : "BEHIND").tracking(arabic ? 0 : -size * 0.05)
                (Text(arabic ? "الكواليس" : "THE SHOW") + Text(".").foregroundColor(accent))
                    .tracking(arabic ? 0 : -size * 0.05)
            }
            .font(.custom(arabic ? "Cairo-Bold" : "Syncopate-Bold", fixedSize: size))
            .lineLimit(1).minimumScaleFactor(0.7)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Button { showingReel = true } label: {
                HStack(spacing: 11) {
                    Image(systemName: "play.fill").font(.system(size: 15)).foregroundStyle(.black)
                        .frame(width: 39, height: 39).background(.white, in: Circle())
                        .accessibilityHidden(true)
                    Text(arabic ? "شاهد الفيديو" : "Watch showreel").font(font(15))
                    Divider().frame(height: 15)
                    Text(verbatim: "0:09").font(.footnote).foregroundStyle(.secondary)
                        .environment(\.layoutDirection, .leftToRight)
                }
                .frame(minHeight: 44)
            }
            .accessibilityIdentifier("elements.reel")
        }
        .padding(.horizontal, width * 0.054).padding(.bottom, 21)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .bottomLeading)
        .background(alignment: .top) {
            photo("hero.jpg", focus: 0.4).frame(height: height * 0.86)
                .overlay(LinearGradient(stops: [
                    .init(color: background, location: 0),
                    .init(color: background.opacity(0.8), location: 0.18),
                    .init(color: background.opacity(0.2), location: 0.42),
                    .init(color: .clear, location: 0.7)
                ], startPoint: .bottom, endPoint: .top))
        }
    }

    private func card(_ service: Service, height: CGFloat) -> some View {
        Button {
            selected = service
            showingServices = true
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "arrow.forward").font(.body.bold())
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .shadow(color: .black, radius: 2).accessibilityHidden(true)
                Spacer(minLength: 8)
                Text(service.title).font(font(16)).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: height)
            .background {
                photo(service.image, focus: service.focus)
                    .overlay(LinearGradient(colors: [.black.opacity(0.94), .clear, .black.opacity(0.25)],
                                            startPoint: .bottom, endPoint: .top))
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("elements.service.\(service.id)")
    }

    private var serviceSheet: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        heading(selected?.title ?? servicesTitle)
                        Spacer()
                        closeButton { showingServices = false }
                    }
                    if let selected {
                        photo(selected.image, focus: selected.focus)
                            .frame(height: min(proxy.size.width * 0.54, 240))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        paragraph(selected.detail)
                        websiteLink(selected.id, arabic ? "تفاصيل الخدمة" : "Explore this service")
                            .accessibilityIdentifier("elements.explore")
                        contact
                    } else {
                        let columns = Array(repeating: GridItem(.flexible(), spacing: 11),
                                            count: typeSize.isAccessibilitySize ? 1 : 2)
                        LazyVGrid(columns: columns, spacing: 11) {
                            ForEach(services) { service in
                                card(service, height: min(proxy.size.width * 0.465, 210))
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
        .presentationDetents([.fraction(0.83), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(white: 0.09))
        .buttonStyle(.plain)
    }

    private func websiteLink(_ slug: String, _ title: String) -> some View {
        let root = URL(string: "https://elements.com.qa/")!
        let site = arabic ? root.appendingPathComponent("ar", isDirectory: true) : root
        let destination = slug.isEmpty ? site : site.appendingPathComponent(slug, isDirectory: true)
        let primary = slug == "get-in-touch"
        let fullWidth = slug.isEmpty || primary
        return Link(destination: destination) {
            HStack(spacing: 8) {
                Text(title)
                Image(systemName: "arrow.up.right").accessibilityHidden(true)
            }
            .font(font(15))
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: primary ? 52 : 44)
            .contentShape(Rectangle())
        }
        .foregroundStyle(fullWidth ? Color.white : accent)
    }

    private var contact: some View {
        websiteLink("get-in-touch", arabic ? "خطّط لفعاليتك" : "Plan your event")
            .background(Color(red: 0.78, green: 0.11, blue: 0.19), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityIdentifier("elements.plan")
    }

    private func closeButton(_ close: @escaping () -> Void) -> some View {
        Button(action: close) {
            Image(systemName: "xmark").foregroundStyle(.white)
                .frame(width: 44, height: 44).background(.black.opacity(0.5), in: Circle())
        }
        .accessibilityLabel(arabic ? "إغلاق" : "Close")
        .accessibilityIdentifier("elements.close")
    }

    private var reel: some View {
        VStack {
            HStack {
                heading(arabic ? "إليمنتس إكسبيرينس" : "Elements Experience")
                Spacer()
                closeButton { showingReel = false }
            }
            .padding(.horizontal, 16)
            if let player {
                VideoPlayer(player: player).accessibilityIdentifier("elements.player")
            } else {
                Spacer()
                Text(arabic ? "الفيديو غير متاح." : "Video unavailable.")
                Spacer()
            }
        }
        .background(Color.black.ignoresSafeArea())
        .onAppear {
            guard let url = Bundle.main.url(forResource: "reel", withExtension: "mp4", subdirectory: "ShowcaseMedia") else { return }
            let reel = AVPlayer(url: url)
            reel.isMuted = true
            player = reel
            reel.play()
        }
        .onChange(of: phase) { _, newPhase in
            if newPhase != .active { player?.pause() }
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }

    private var servicesTitle: String { arabic ? "ماذا نقدّم" : "What we do" }

    private struct Service: Identifiable {
        let id: String
        let image: String
        let focus: CGFloat
        let title: String
        let detail: String
    }

    private var services: [Service] {
        [
            Service(id: "corporate-events", image: "corporate.webp", focus: 0.74,
                    title: arabic ? "فعاليات الشركات" : "Corporate events",
                    detail: arabic ? "من حفل إطلاق منتج إلى لقاء الشركة السنوي، نصمّم المكان ونجهّز المسرح وندير الفعالية."
                                   : "A product launch, a gala or a company gathering. We design the room, set the stage and run the show."),
            Service(id: "weddings", image: "weddings.webp", focus: 0.66,
                    title: arabic ? "حفلات الزفاف" : "Weddings",
                    detail: arabic ? "نخطط لحفل زفافكما بما يعكس ذوقكما، من لحظة وصول الضيوف حتى نهاية السهرة."
                                   : "We plan the ceremony and reception around you, from the first guest’s arrival to the last dance."),
            Service(id: "festivals-concerts", image: "concerts.jpg", focus: 0.50,
                    title: arabic ? "المهرجانات والحفلات" : "Festivals & concerts",
                    detail: arabic ? "نجمع الفنانين وفرق الإنتاج والجمهور في عروض حيّة في قطر."
                                   : "We bring artists, stage crews and audiences together for live shows in Qatar."),
            Service(id: "private-parties", image: "private.webp", focus: 0.82,
                    title: arabic ? "الحفلات الخاصة" : "Private parties",
                    detail: arabic ? "أخبرنا عن مناسبتك وضيوفك لنصمّم المكان والبرنامج بما يناسبهم."
                                   : "Tell us who’s coming and what you’re celebrating. We’ll plan a setting and a programme around your guests."),
            Service(id: "exhibitions-conferences", image: "exhibitions.webp", focus: 0.61,
                    title: arabic ? "المعارض والمؤتمرات" : "Exhibitions & conferences",
                    detail: arabic ? "نخطط لرحلة الزائر من مكاتب التسجيل إلى قاعات المحاضرات وجلسات النقاش."
                                   : "From registration desks to speaker sessions, we plan the way visitors move through your event."),
            Service(id: "production-technical", image: "production.webp", focus: 0.60,
                    title: arabic ? "الإنتاج التقني" : "Technical production",
                    detail: arabic ? "تعمل فرق الإضاءة والصوت والفيديو والمسرح معاً من أول بروفة حتى ختام العرض."
                                   : "Lighting, sound, video and stage crews work together from the first rehearsal to the final cue.")
        ]
    }
}
