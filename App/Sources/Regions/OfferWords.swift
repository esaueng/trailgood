import SwiftUI

/// What stands on the strip beside the button. Half of the names are too long for one line there, so they get smaller, and then
/// go on in a second line. The strip stays as low as it is.
struct OfferWords: View {
    let title: String
    let region: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.custom("NationalPark-Bold", size: 17, relativeTo: .headline)).lineLimit(1)
            ViewThatFits(in: .horizontal) {
                Text(region).font(.subheadline).lineLimit(1)
                Text(region).font(.caption).lineLimit(1)
                // Into the empty space under the title, so that two lines stay clear of the strip's edges.
                Text(region).font(.caption2).multilineTextAlignment(.leading).padding(.top, -2)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
