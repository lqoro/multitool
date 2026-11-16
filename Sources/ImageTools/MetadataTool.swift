import ImageIO
import KitCore
import SwiftUI

enum MetadataStripper {
    /// ImageIO properties of the first image in the file, or nil if it cannot be read.
    static func properties(of url: URL) -> [CFString: Any]? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    }

    /// A clean copy: same pixels and format (PNG when macOS cannot write the format), no EXIF, GPS,
    /// IPTC or XMP. With `keepOrientation` only the rotation tag survives, so the photo still displays
    /// the right way up.
    static func strip(_ url: URL, keepOrientation: Bool) throws -> (data: Data, format: ImageFormat) {
        let source = try ImageCodec.load(url, upright: false)
        let format = ImageFormat.keeping(source.format)
        var properties: [CFString: Any] = [:]
        if keepOrientation, let orientation = source.properties[kCGImagePropertyOrientation] {
            properties[kCGImagePropertyOrientation] = orientation
        }
        return (try ImageCodec.encode(source.image, as: format, quality: 0.92, properties: properties), format)
    }

    /// Human-readable list of the personal details a photo carries.
    static func findings(in properties: [CFString: Any]) -> [(label: String, value: String)] {
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]
        let iptc = properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any] ?? [:]
        var rows: [(String, String)] = []

        if let latitude = (gps[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue,
           let longitude = (gps[kCGImagePropertyGPSLongitude] as? NSNumber)?.doubleValue {
            let latRef = gps[kCGImagePropertyGPSLatitudeRef] as? String ?? "N"
            let lonRef = gps[kCGImagePropertyGPSLongitudeRef] as? String ?? "E"
            rows.append(("Location", String(format: "%.4f° %@, %.4f° %@", latitude, latRef, longitude, lonRef)))
        } else if !gps.isEmpty {
            rows.append(("Location", "\(gps.count) GPS fields"))
        }
        let camera = [tiff[kCGImagePropertyTIFFMake], tiff[kCGImagePropertyTIFFModel]].compactMap { $0 as? String }.joined(separator: " ")
        if !camera.isEmpty { rows.append(("Camera", camera)) }
        if let lens = exif[kCGImagePropertyExifLensModel] as? String { rows.append(("Lens", lens)) }
        if let date = (exif[kCGImagePropertyExifDateTimeOriginal] ?? tiff[kCGImagePropertyTIFFDateTime]) as? String {
            rows.append(("Date", date))
        }
        if let software = tiff[kCGImagePropertyTIFFSoftware] as? String { rows.append(("Software", software)) }
        if let artist = (tiff[kCGImagePropertyTIFFArtist] ?? iptc[kCGImagePropertyIPTCByline]) as? String {
            rows.append(("Author", artist))
        }
        if let copyright = (tiff[kCGImagePropertyTIFFCopyright] ?? iptc[kCGImagePropertyIPTCCopyrightNotice]) as? String {
            rows.append(("Copyright", copyright))
        }
        if !exif.isEmpty { rows.append(("EXIF", "\(exif.count) fields")) }
        if !iptc.isEmpty { rows.append(("IPTC", "\(iptc.count) fields")) }
        if let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue, orientation != 1 {
            rows.append(("Rotation tag", Turn(exifOrientation: orientation).summary))
        }
        return rows.map { (label: $0.0, value: $0.1) }
    }
}

struct MetadataTool: View {
    @StateObject private var model = BatchModel()
    @State private var keepOrientation = true

    var body: some View {
        let keepOrientation = keepOrientation
        BatchToolView(
            toolName: "Remove Metadata", accepts: ImageCodec.inputTypes, actionTitle: "Remove Metadata",
            dropPrompt: "Drop photos or a folder", model: model
        ) {
            OptionsPanel {
                OptionRow("Keep orientation") { Toggle("Keep orientation", isOn: $keepOrientation).toggleStyle(.switch) }
                OptionNote("Location, camera, dates and other EXIF, IPTC and XMP details are left out of the copies. With Keep orientation on, only the rotation tag stays so photos display the right way up. Originals keep their metadata, so share the copies.")
            }
        } preview: {
            found
        } process: { job in
            try await offMain {
                let clean = try MetadataStripper.strip(job.input, keepOrientation: keepOrientation)
                let output = Output.url(for: job.input, in: job.outputFolder, ext: clean.format.ext)
                try clean.data.write(to: output, options: .atomic)
                return [output]
            }
        }
    }

    /// What the selected photo currently carries.
    @ViewBuilder private var found: some View {
        if let url = model.selectedURL {
            let rows = MetadataStripper.properties(of: url).map(MetadataStripper.findings) ?? []
            VStack(alignment: .leading, spacing: 6) {
                Text("Found in \(url.lastPathComponent)").font(.headline).lineLimit(1).truncationMode(.middle)
                if rows.isEmpty {
                    Text("No location, camera or date details.").foregroundStyle(.secondary)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                        ForEach(rows, id: \.label) { row in
                            GridRow {
                                Text(row.label).foregroundStyle(.secondary)
                                Text(row.value).textSelection(.enabled).lineLimit(1)
                            }
                        }
                    }
                    .font(.callout)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(padding: 10)
        }
    }
}
