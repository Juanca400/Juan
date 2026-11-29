import SwiftUI

struct HistoryView: View {
    @ObservedObject var store: MeasurementStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            List {
                if store.items.isEmpty {
                    ContentUnavailableView("Sin medidas guardadas",
                                           systemImage: "ruler",
                                           description: Text("Mide y toca el botón de guardar para armar tu memoria de cantidades."))
                } else {
                    Section("Suma por unidad") {
                        ForEach(store.totales) { t in
                            HStack {
                                Text(t.unidad)
                                Spacer()
                                Text(Fmt.n(t.total, 3)).monospacedDigit().bold()
                            }
                        }
                    }
                    Section("Medidas") {
                        ForEach(store.items) { m in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(m.descripcion).font(.headline)
                                    Spacer()
                                    Text("\(Fmt.n(m.cantidad, 3)) \(m.unidad)")
                                        .font(.headline)
                                        .monospacedDigit()
                                }
                                Text(m.detalle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text("\(m.tipo) · \(m.fecha.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .onDelete { store.delete(at: $0) }
                    }
                }
            }
            .navigationTitle("Cantidades")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if !store.items.isEmpty, let url = store.exportCSV() {
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                    Menu {
                        Button("Borrar todo", role: .destructive) { confirmDelete = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .confirmationDialog("¿Borrar todas las medidas?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Borrar todo", role: .destructive) { store.deleteAll() }
            }
        }
    }
}
