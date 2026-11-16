import Foundation
import Photos
import KitCore

/// Adds images to Photos albums named after their source. Originals stay where they are.
enum PhotosAlbums {
    static func add(_ plan: [(url: URL, group: String)]) async throws -> Int {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            throw ToolError("Photos access was not allowed. Turn it on for this app in System Settings > Privacy & Security > Photos.")
        }
        var added = 0
        for (group, items) in Dictionary(grouping: plan, by: \.group).sorted(by: { $0.key < $1.key }) {
            try await PHPhotoLibrary.shared().performChanges {
                let request: PHAssetCollectionChangeRequest?
                if let existing = album(named: group) {
                    request = PHAssetCollectionChangeRequest(for: existing)
                } else {
                    request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: group)
                }
                var placeholders: [PHObjectPlaceholder] = []
                for item in items {
                    let creation = PHAssetCreationRequest.forAsset()
                    creation.addResource(with: .photo, fileURL: item.url, options: nil)
                    if let placeholder = creation.placeholderForCreatedAsset { placeholders.append(placeholder) }
                }
                request?.addAssets(placeholders as NSArray)
            }
            added += items.count
        }
        return added
    }

    private static func album(named title: String) -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", title)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject
    }
}
