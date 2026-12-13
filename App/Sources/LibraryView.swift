import SwiftUI

@MainActor
struct LibraryView: View {
    @StateObject private var model = LibraryModel()
    @State private var playing: GameEntry?
    @State private var showHelp = false

    var body: some View {
        NavigationStack {
            Group {
                if model.games.isEmpty {
                    emptyState
                } else {
                    List(model.games) { game in
                        row(game)
                            .listRowBackground(Color(red: 0.09, green: 0.10, blue: 0.12))
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Color(red: 0.05, green: 0.06, blue: 0.08))
            .navigationTitle("Cocoplayer")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showHelp = true
                    } label: {
                        Image(systemName: "questionmark.circle")
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        model.reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
        .tint(Color(red: 0.45, green: 0.85, blue: 0.55))
        .onAppear { model.reload() }
        .fullScreenCover(item: $playing) { game in
            KrkrGameView(folder: game.folder, exeName: game.exe) {
                playing = nil
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showHelp) {
            HelpView()
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "books.vertical")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("Пока пусто")
                .font(.title2.weight(.semibold))
            Text("Положи папку игры в Cocoplayer/Games — она появится здесь.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 32)
            Button("Как это сделать") { showHelp = true }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ game: GameEntry) -> some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 10)
                .fill(LinearGradient(colors: [Color(red: 0.45, green: 0.85, blue: 0.55).opacity(0.35),
                                              Color(red: 0.20, green: 0.35, blue: 0.60).opacity(0.35)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 56, height: 74)
                .overlay(
                    Image(systemName: "book.closed")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.85))
                )
            VStack(alignment: .leading, spacing: 4) {
                Text(game.title)
                    .font(.headline)
                if !game.subtitle.isEmpty {
                    Text(game.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Text(ByteFormat.string(game.size))
                    Text("·")
                    Text(game.folder.lastPathComponent)
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 8)
            Button {
                playing = game
            } label: {
                Image(systemName: "play.fill")
                    .font(.headline)
                    .frame(width: 42, height: 42)
            }
            .buttonStyle(.borderedProminent)
            .clipShape(Circle())
        }
        .padding(.vertical, 6)
    }
}

struct HelpView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    step(1, "Открой «Файлы» на iPhone.")
                    step(2, "Зайди в «На iPhone» → «Cocoplayer» → «Games».")
                    step(3, "Скопируй туда папку игры целиком. Внутри должны лежать data.xp3, voice.xp3, patch.xp3 и остальные архивы.")
                    step(4, "Вернись в Cocoplayer и нажми «Обновить» — карточка появится сама.")

                    Divider()

                    Text("Для Nekopara Vol. 1")
                        .font(.headline)
                    Text("Папка: data.xp3, emote.xp3, voice.xp3, evimage.xp3, patch.xp3, adultsonly.xp3. В репаке ARMENIAC перевод уже внутри patch.xp3 — менять ничего не нужно, голоса остаются японскими.")
                        .foregroundStyle(.secondary)
                        .font(.callout)

                    Text("Файлы игры в приложение не входят и никуда не загружаются: плеер запускает только то, что ты положил сам.")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                }
                .padding(20)
            }
            .navigationTitle("Как добавить игру")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.callout.weight(.bold))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.accentColor.opacity(0.2)))
            Text(text)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
