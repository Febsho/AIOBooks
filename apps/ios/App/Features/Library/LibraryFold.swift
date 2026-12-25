import SwiftUI

struct LibrarySpread: View {
  let leaves: [LibraryLeaf]
  let paper: LibraryPaper
  let size: CGSize
  private var pair: Bool { leaves.count > 1 }
  private var width: CGFloat { size.width / (pair ? 2 : 1) }
  var body: some View {
    if paper.size == "Fit page" {
      pages.frame(width: size.width, height: size.height)
    } else {
      ScrollView([.horizontal, .vertical]) {
        pages.frame(minWidth: size.width, minHeight: size.height, alignment: .top)
      }.defaultScrollAnchor(.top)
    }
  }
  private var pages: some View {
    HStack(alignment: paper.size == "Fit page" ? .center : .top, spacing: 0) {
      ForEach(paper.rtl ? Array(leaves.reversed()) : leaves) { leaf in
        let left = pair && (paper.rtl ? leaf.id == leaves.last?.id : leaf.id == leaves.first?.id)
        if let image = leaf.image {
          let fit = paper.size == "Fit page"
          let w = width * (paper.size == "Enlarge" ? 1.65 : 1)
          Image(uiImage: image).resizable().scaledToFit()
            .background(Color.white)
            .overlay { if paper.tone == "Warm" { paper.color.blendMode(.multiply) } }
            .compositingGroup()
            .modifier(LibraryNight(enabled: paper.tone == "Night"))
            .frame(
              width: w, height: fit ? size.height : nil,
              alignment: !pair ? .center : left ? .trailing : .leading
            )
            .accessibilityLabel("Page \(leaf.id+1)").accessibilityValue(leaf.text)
        } else {
          ScrollView {
            Text(leaf.text).font(.system(paper.size == "Enlarge" ? .title2 : .body, design: .serif))
              .lineSpacing(6).textSelection(.enabled).padding().frame(
                maxWidth: AdaptiveLayout(size: size).isWide ? AdaptiveLayout.pageWidth : .infinity,
                alignment: .topLeading)
              .frame(maxWidth: .infinity)
          }.foregroundStyle(paper.tone == "Night" ? Color.white : .black)
            // On a wide screen the sheet of text is only as wide as its column.
            .frame(width: AdaptiveLayout(size: size).isWide ? min(width, AdaptiveLayout.pageWidth) : width,
                   height: size.height)
            .background(paper.color)
            .frame(width: width)
        }
      }
    }.environment(\.layoutDirection, .leftToRight)
      .overlay {
        if pair {
          LinearGradient(
            colors: [
              .clear, .black.opacity(0.13), .black.opacity(0.26), .black.opacity(0.09), .clear,
            ], startPoint: .leading, endPoint: .trailing
          ).frame(width: 28).allowsHitTesting(false)
        }
      }
  }
}
private struct LibraryNight: ViewModifier {
  let enabled: Bool
  @ViewBuilder func body(content: Content) -> some View {
    if enabled {
      content.colorInvert().hueRotation(.degrees(180)).brightness(-0.06)
    } else {
      content
    }
  }
}

// Work in coordinates where the grabbed edge is on the right. Reflect the
// moving leaf about the crease, revealing the next verso on paired spreads.
struct LibraryFold: View, Animatable {
  let old: [LibraryLeaf]
  let new: [LibraryLeaf]
  let paper: LibraryPaper
  let size: CGSize
  let forward: Bool
  let grab: Double
  var progress: Double
  nonisolated var animatableData: Double {
    get { progress }
    set { progress = newValue }
  }
  // The area the artwork really covers when fitted, so the turn never paints the margins.
  // Text pages have no artwork and fill the canvas.
  private var book: CGSize {
    var page = CGSize.zero
    var cells = 1.0
    for leaves in [old, new] {
      let columns = leaves.count > 1 ? 2.0 : 1
      cells = max(cells, columns)
      for leaf in leaves {
        guard let image = leaf.image?.size, image.width > 0, image.height > 0 else { return size }
        let scale = min(size.width / columns / image.width, size.height / image.height)
        page.width = max(page.width, image.width * scale)
        page.height = max(page.height, image.height * scale)
      }
    }
    return CGSize(width: min(size.width, page.width * cells), height: page.height)
  }
  var body: some View {
    let book = book
    let pair = old.count == 2 && new.count == 2
    let unfold = !pair && !forward
    let reverse = pair ? (forward == paper.rtl) : paper.rtl
    let t = unfold ? 1 - progress : progress
    let w = book.width
    let h = book.height
    let x = w * (1 - t * (pair ? 0.5 : 1))
    let length = w - x
    let sign: CGFloat = reverse ? -1 : 1
    let slope = sign * (0.5 - grab) * 0.22 * sin(t * .pi)
    let crease = CGAffineTransform(a: 1, b: 0, c: slope, d: 1, tx: -slope * h / 2, ty: 0)
    let pivot = UnitPoint(x: reverse ? 1 - x / max(w, 1) : x / max(w, 1), y: 0.5)
    let leading: Alignment = reverse ? .trailing : .leading
    let trailing: Alignment = reverse ? .leading : .trailing
    let front = unfold ? new : old
    let under = unfold ? old : new
    ZStack {
      LibrarySpread(leaves: under, paper: paper, size: book)
      LibrarySpread(leaves: front, paper: paper, size: book)
        .background(paper.color)
        .mask(alignment: leading) { Rectangle().frame(width: max(0, x)).transformEffect(crease) }
      LibrarySpread(leaves: pair ? new : front, paper: paper, size: book)
        .background(paper.color)
        .scaleEffect(x: pair ? 1 : -1)
        .overlay { if !pair { paper.color.opacity(0.76) } }
        .mask(alignment: leading) { Rectangle().frame(width: max(0, length)) }
        .offset(x: sign * (x - length))
        .rotationEffect(.radians(-2 * atan(slope)), anchor: pivot)
        .shadow(color: .black.opacity(0.28), radius: 12, x: -sign * 7)
      LinearGradient(
        colors: [.black.opacity(0.22), .clear, .white.opacity(0.23), .black.opacity(0.17)],
        startPoint: reverse ? .trailing : .leading, endPoint: reverse ? .leading : .trailing
      )
      .frame(width: max(0, length), height: h).frame(width: w, alignment: trailing).offset(
        x: -sign * length
      )
      .transformEffect(crease)
      .opacity(sin(t * .pi))
    }.frame(width: w, height: h).clipped()
      .frame(width: size.width, height: size.height)
  }
}
