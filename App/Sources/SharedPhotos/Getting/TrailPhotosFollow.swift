import Observation
import TrailKit

extension TrailPhotos {
    /// From here on it goes along with the maps on this iPhone, the trails, the connection, the setting, and every hike.
    func follow(_ model: AppModel) {
        guard isOffered, following == nil else { return }
        #if DEBUG
            FrameTimes.begin()
        #endif
        let moments = Observations { @MainActor [weak model] () -> (Moment, Edition)? in
            // Before the maps are read there seem to be none, and all pictures would go.
            guard let model, case .ready(let edition) = model.state, !model.maps.regions.isEmpty else { return nil }
            return (
                Moment(
                    areWanted: Self.areWanted.value, regions: Set(model.maps.files.keys), edition: edition.number,
                    connection: model.maps.connection.kind, isOnAHike: model.isOnAHike),
                edition
            )
        }
        following = Task { [weak self] in
            for await now in moments {
                if let (moment, edition) = now { self?.take(moment) { edition.outline($0)?.region } }
            }
        }
    }
}
