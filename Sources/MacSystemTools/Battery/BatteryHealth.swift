import SwiftUI
import KitCore

@MainActor
private final class BatteryModel: ObservableObject {
    @Published var battery: BatteryInfo?
    @Published var accessories: [AccessoryBattery] = []
    @Published var isLoading = false
    @Published var error: String?

    func refresh() {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        Task {
            do {
                async let battery = Shell.runChecked(BatteryParsing.ioreg, BatteryParsing.batteryArguments)
                async let power = Shell.run(BatteryParsing.systemProfiler, BatteryParsing.powerProfileArguments)
                async let bluetooth = Shell.run(BatteryParsing.systemProfiler, BatteryParsing.bluetoothProfileArguments)
                async let hid = Shell.run(BatteryParsing.ioreg, BatteryParsing.accessoryArguments)
                let info = BatteryParsing.parseBattery(ioregPlist: Data(try await battery.stdout.utf8))
                self.battery = BatteryParsing.merge(powerProfile: Data(try await power.stdout.utf8), into: info)
                self.accessories = BatteryParsing.mergeAccessories(
                    BatteryParsing.parseBluetoothAccessories(Data(try await bluetooth.stdout.utf8)),
                    BatteryParsing.parseIORegAccessories(Data(try await hid.stdout.utf8))
                )
            } catch {
                self.error = error.localizedDescription
            }
            isLoading = false
        }
    }
}

struct BatteryHealthView: View {
    @StateObject private var model = BatteryModel()

    var body: some View {
        ToolLayout {
            VStack(spacing: Theme.spacing) {
                if let error = model.error { ErrorBanner(error) }
                if let battery = model.battery {
                    if battery.isInstalled {
                        BatteryCard(battery: battery)
                    } else {
                        EmptyState(symbol: "desktopcomputer", title: "This Mac has no built-in battery",
                                   detail: "Accessory batteries are listed on the right.")
                            .card()
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } sidebar: {
            VStack(spacing: Theme.spacing) {
                if let battery = model.battery, battery.isInstalled || battery.chargerWatts != nil { ChargerCard(battery: battery) }
                AccessoriesCard(accessories: model.accessories)
                HStack {
                    Button("Refresh") { model.refresh() }.disabled(model.isLoading)
                    if model.isLoading { ProgressView().controlSize(.small) }
                    Spacer()
                }
                Spacer(minLength: 0)
            }
        }
        .onAppear { model.refresh() }
    }
}

private struct BatteryCard: View {
    let battery: BatteryInfo

    private var healthTint: Color {
        guard let capacity = battery.maximumCapacityPercent else { return .secondary }
        return capacity >= 80 ? .green : capacity >= 70 ? .orange : .red
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 24) {
                figure(battery.maximumCapacityPercent.map { "\($0)%" } ?? "–", caption: "Maximum capacity", tint: healthTint)
                figure(battery.cycleCount.map { "\($0)" } ?? "–", caption: "Cycles of \(battery.ratedCycles) rated", tint: .primary)
                figure(battery.chargePercent.map { "\($0)%" } ?? "–", caption: status, tint: .primary)
            }
            if let cycles = battery.cycleCount {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: min(Double(cycles) / Double(battery.ratedCycles), 1))
                        .tint(cycles >= battery.ratedCycles ? .orange : .accentColor)
                    Text("\(BatteryParsing.percent(cycles, of: battery.ratedCycles))% of rated cycle life used")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            VStack(spacing: 8) {
                if let condition = battery.condition { InfoRow("Condition", condition, tint: condition == "Good" ? .green : .orange) }
                if let temperature = battery.temperatureCelsius {
                    InfoRow("Temperature", String(format: "%.1f °C", temperature), tint: temperature >= 40 ? .orange : nil)
                }
                if let current = battery.currentMaxCapacitymAh, let design = battery.designCapacitymAh {
                    InfoRow("Full charge capacity", "\(current) of \(design) mAh")
                }
                if let minutes = battery.minutesRemaining {
                    InfoRow(battery.isCharging ? "Time until full" : "Time remaining", BatteryParsing.timeText(minutes: minutes))
                }
            }
            OptionNote("Batteries are designed to keep about 80% of their original capacity at the rated cycle count.")
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card(padding: 20)
    }

    private var status: String {
        if battery.isFullyCharged { return "Fully charged" }
        if battery.isCharging { return "Charging" }
        return battery.isPluggedIn ? "Plugged in, not charging" : "On battery"
    }

    private func figure(_ value: String, caption: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(tint)
            Text(caption).font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ChargerCard: View {
    let battery: BatteryInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Charger").font(.headline)
            if let watts = battery.chargerWatts {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(watts)").font(.system(size: 30, weight: .bold, design: .rounded))
                    Text("watts").foregroundStyle(.secondary)
                }
                if let name = battery.chargerName { Text(name).font(.callout).foregroundStyle(.secondary) }
            } else {
                Text(battery.isPluggedIn ? "Connected, wattage not reported" : "Not plugged in").foregroundStyle(.secondary)
            }
            OptionNote("A low-wattage charger, a weak cable or a hub slows charging.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

private struct AccessoriesCard: View {
    let accessories: [AccessoryBattery]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Accessories").font(.headline)
            if accessories.isEmpty {
                Text("No connected accessory reports a battery level.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(accessories) { accessory in
                VStack(alignment: .leading, spacing: 4) {
                    Text(accessory.name).font(.callout.weight(.medium)).lineLimit(1)
                    ForEach(accessory.levels, id: \.label) { level in
                        HStack(spacing: 8) {
                            Text(level.label).font(.caption).foregroundStyle(.secondary).frame(width: 46, alignment: .leading)
                            ProgressView(value: Double(level.percent) / 100).tint(level.percent <= 20 ? .red : .green)
                            Text("\(level.percent)%").font(.caption.monospacedDigit()).frame(width: 36, alignment: .trailing)
                        }
                    }
                }
                .padding(8)
                .background(Theme.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}
