import XCTest
import MapKit
@testable import LocSign

@MainActor
final class LocationAddressSearchTests: XCTestCase {
    private func makeModel(
        _ makeSearch: @escaping @MainActor (String) -> LocationAddressRequest
    ) throws -> LocationViewModel {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        return LocationViewModel(settings: InstallationSettings(directory: directory, defaults: defaults),
                                 makeAddressSearch: makeSearch)
    }

    private func item(_ name: String) -> MKMapItem {
        let place = MKMapItem(placemark: MKPlacemark(coordinate: .init(latitude: 31, longitude: 118)))
        place.name = name
        return place
    }

    func testEditingRemovesVisibleResultsWithoutStartingAnotherSearchOrSelectingAPlace() async throws {
        let first = item("A")
        var queries: [String] = []
        let model = try makeModel { query in
            queries.append(query)
            return .init(results: { [first] }, cancel: {})
        }
        model.searchText = "  A  "
        await model.searchAddress()?.value
        XCTAssertEqual(model.searchResults.first?.name, "A")
        model.searchText = "B"
        XCTAssertTrue(model.searchResults.isEmpty)
        XCTAssertEqual(queries, ["A"])
        XCTAssertNil(model.selected)
    }

    func testClearingWhileMapKitIsRunningDropsLateSuccessAndFailure() async throws {
        for fails in [false, true] {
            let started = expectation(description: "Map request started")
            var release: CheckedContinuation<Void, Never>?
            var cancelled = false
            let first = item("A")
            let model = try makeModel { _ in
                .init(results: {
                    await withCheckedContinuation { continuation in
                        release = continuation
                        started.fulfill()
                    }
                    if fails { throw URLError(.timedOut) }
                    return [first]
                }, cancel: { cancelled = true })
            }
            model.searchText = "A"
            let request = model.searchAddress()
            await fulfillment(of: [started], timeout: 5)
            model.searchText = ""
            XCTAssertTrue(cancelled)
            XCTAssertFalse(model.isSearching)
            release?.resume()
            await request?.value
            XCTAssertTrue(model.searchResults.isEmpty)
            XCTAssertNil(model.searchMessage)
            XCTAssertNil(model.error)
        }
    }

    func testEditBeforeLookupStartsSkipsSupersededRequest() async throws {
        var started = false
        let model = try makeModel { _ in
            .init(results: { started = true; return [] }, cancel: {})
        }
        model.searchText = "A"
        let request = model.searchAddress()
        model.searchText = "B"
        await request?.value
        XCTAssertFalse(started)
        XCTAssertFalse(model.isSearching)
        XCTAssertNil(model.searchMessage)
    }

    func testOlderCompletionLeavesNewerRequestRunning() async throws {
        let firstStarted = expectation(description: "First lookup started")
        let secondStarted = expectation(description: "Second lookup started")
        var finishFirst: CheckedContinuation<Void, Never>?
        var finishSecond: CheckedContinuation<Void, Never>?
        let model = try makeModel { query in
            .init(results: {
                await withCheckedContinuation { continuation in
                    if query == "A" {
                        finishFirst = continuation
                        firstStarted.fulfill()
                    } else {
                        finishSecond = continuation
                        secondStarted.fulfill()
                    }
                }
                return [self.item(query)]
            }, cancel: {})
        }
        model.searchText = "A"
        let firstRequest = model.searchAddress()
        await fulfillment(of: [firstStarted], timeout: 5)
        model.searchText = "B"
        let secondRequest = model.searchAddress()
        await fulfillment(of: [secondStarted], timeout: 5)
        finishFirst?.resume()
        await firstRequest?.value
        XCTAssertTrue(model.isSearching)
        XCTAssertTrue(model.searchResults.isEmpty)
        finishSecond?.resume()
        await secondRequest?.value
        XCTAssertFalse(model.isSearching)
        XCTAssertEqual(model.searchResults.first?.name, "B")
    }

    func testRetryClearsPreviousResultsAndSearchFailurePreservesLocationError() async throws {
        let first = item("A")
        var calls = 0
        let model = try makeModel { _ in
            calls += 1
            if calls == 1 { return .init(results: { [first] }, cancel: {}) }
            return .init(results: { throw URLError(.notConnectedToInternet) }, cancel: {})
        }
        model.selectManual()
        let locationError = try XCTUnwrap(model.error)
        model.searchText = "A"
        await model.searchAddress()?.value
        XCTAssertEqual(model.error, locationError)
        let retry = model.searchAddress()
        XCTAssertTrue(model.searchResults.isEmpty)
        await retry?.value
        XCTAssertNotNil(model.searchMessage)
        XCTAssertEqual(model.error, locationError)
        model.searchText = "B"
        XCTAssertNil(model.searchMessage)
    }

    func testEmptyResponseAndMapKitNoMatchHaveTheSameFeedback() async throws {
        for reportsError in [false, true] {
            let model = try makeModel { _ in
                .init(results: {
                    if reportsError {
                        throw NSError(domain: MKErrorDomain, code: Int(MKError.Code.placemarkNotFound.rawValue))
                    }
                    return []
                }, cancel: {})
            }
            model.searchText = "A"
            await model.searchAddress()?.value
            XCTAssertEqual(model.searchMessage, "未找到匹配地点，可尝试街道名或附近地标。")
            XCTAssertNil(model.error)
            XCTAssertTrue(model.searchResults.isEmpty)
            XCTAssertFalse(model.isSearching)
        }
    }
}
