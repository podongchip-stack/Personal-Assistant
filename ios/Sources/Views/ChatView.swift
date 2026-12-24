import AVFoundation
import SwiftUI

struct ChatView: View {
    /// A turn on screen. It keeps its identity while the reply arrives, so that the message does not jump.
    private struct Item: Identifiable {
        let id: UUID
        let message: String
        var turn: ChatTurn?
        var sendError: String?
    }

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    @State private var items: [Item] = []
    /// The item whose reply has just arrived.
    @State private var talkingItem: UUID?
    @State private var draft = ""
    @State private var speech = SpeechInput()
    /// A message is being answered or the conversation is being reset.
    @State private var isBusy = false
    @State private var asksToReset = false
    @State private var errorMessage: String?
    @State private var savedCount = 0
    @State private var undoneCount = 0
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if items.isEmpty, errorMessage == nil {
                        says(.idle) {
                            Text("“내일 오후 3시에 치과 예약 있어”처럼 적으면 일정이나 건강 기록으로 저장해요.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(items) { item in
                        turn(item)
                            .transition(Motion.rise)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
            }
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(.top, for: .alignment)
            .scrollDismissesKeyboard(.interactively)
            if let message = errorMessage ?? speech.problem {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Color.sunday)
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .transition(Motion.rise)
            }
            composer
        }
        .task(id: app.revision) { await load() }
        .onChange(of: isFocused) {
            withAnimation(Motion.slide) { app.isTyping = isFocused }
            // Words that arrive later would overwrite what is being typed.
            if isFocused { speech.cancel() }
        }
        .onChange(of: speech.isActive) {
            // After speaking, the keyboard opens so that the text can be corrected and sent.
            guard !speech.isActive, speech.problem == nil, !trimmedDraft.isEmpty,
                  scenePhase == .active, app.tab == .chat
            else { return }
            isFocused = true
        }
        .onChange(of: scenePhase) {
            if scenePhase == .background { speech.stop() }
        }
        .onDisappear { speech.stop() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in
            speech.stop()
        }
        .sensoryFeedback(.success, trigger: savedCount)
        .sensoryFeedback(.impact(weight: .light), trigger: undoneCount)
    }

    private var header: some View {
        HStack {
            Text("대화")
                .font(.title.bold())
            Spacer()
            if !items.isEmpty {
                Button("새 대화") { asksToReset = true }
                    .font(.subheadline)
                    .buttonStyle(.plain)
                    .foregroundStyle(isBusy ? .secondary : .primary)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                    .disabled(isBusy)
                    .transition(.opacity)
            }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 24)
        .padding(.top, 7)
        .padding(.bottom, 3)
        .confirmationDialog("새 대화를 시작할까요?", isPresented: $asksToReset, titleVisibility: .visible) {
            Button("새 대화 시작", role: .destructive, action: reset)
            Button("그만두기", role: .cancel) {}
        } message: {
            Text("지금까지의 대화는 다시 볼 수 없어요. 저장된 일정과 건강 기록은 그대로 남아요.")
        }
    }

    /// One field with the microphone inside. The return key of the keyboard sends.
    private var composer: some View {
        HStack(alignment: .bottom, spacing: 0) {
            TextField(speech.isListening ? "듣고 있어요" : "일정이나 몸 상태를 적어 주세요", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .focused($isFocused)
                .submitLabel(.send)
                .onChange(of: draft, sendOnReturn)
                .padding(.leading, 18)
                .padding(.vertical, 12)
            Button(action: toggleSpeech) {
                Image(systemName: speech.isListening ? "stop.fill" : "mic.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(speech.isListening ? Color.sunday : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 48, height: 46)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(isBusy)
            .accessibilityLabel(speech.isListening ? "말하기 끝내기" : "말로 입력")
        }
        .frame(minHeight: 46)
        .background(Color.bubble, in: .rect(cornerRadius: 23))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func turn(_ item: Item) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(item.message)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color.bubble, in: .rect(cornerRadius: 20))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 48)
            says(mood(of: item)) { answer(item) }
            if let turn = item.turn, !turn.changes.isEmpty {
                VStack(spacing: 0) {
                    ForEach(turn.changes) { change in
                        ChangeRow(change: change, edit: edit, cancel: { cancel(change) })
                    }
                }
                .transition(Motion.fold)
            }
        }
        .clipped()
    }

    @ViewBuilder
    private func answer(_ item: Item) -> some View {
        if let turn = item.turn {
            if let reply = turn.reply {
                MarkdownText(reply)
                    .transition(.opacity)
            } else {
                Text("답을 만들지 못했어요. 아래에 저장된 기록이 있으면 그대로 남아 있어요.")
                    .foregroundStyle(.secondary)
            }
        } else if let sendError = item.sendError {
            Text(sendError)
                .foregroundStyle(Color.sunday)
        } else {
            Text("생각하는 중")
                .foregroundStyle(.secondary)
        }
    }

    /// Haru with its words to the right.
    private func says(_ mood: ChatHaru.Mood, @ViewBuilder words: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ChatHaru(mood: mood)
            words()
                .padding(.top, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func mood(of item: Item) -> ChatHaru.Mood {
        if item.turn == nil, item.sendError == nil { return .thinking }
        return item.id == talkingItem ? .talking : .idle
    }

    /// Moves Haru's mouth for about as long as it takes to read the reply, but not for long.
    private func talk(_ id: UUID, for reply: String) {
        talkingItem = id
        Task {
            try? await Task.sleep(for: .seconds(min(max(Double(reply.count) * 0.05, 1), 4)))
            if talkingItem == id { talkingItem = nil }
        }
    }

    private var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Speech is added after what is already in the field. The user checks it and sends it.
    private func toggleSpeech() {
        if speech.isListening {
            speech.stop()
            return
        }
        isFocused = false
        errorMessage = nil
        let start = trimmedDraft.isEmpty ? "" : trimmedDraft + " "
        Task {
            await speech.start { draft = start + $0 }
        }
    }

    /// A field with several lines takes the return key as a new line, so a typed one is removed and sends instead.
    /// Pasted text keeps its lines.
    private func sendOnReturn(old: String, new: String) {
        guard isFocused, new.count == old.count + 1 else { return }
        let position = zip(old, new).prefix { $0 == $1 }.count
        guard new[new.index(new.startIndex, offsetBy: position)].isNewline else { return }
        draft = old
        send()
    }

    private func send() {
        guard let api = app.api, !isBusy, !trimmedDraft.isEmpty else { return }
        speech.cancel()
        let item = Item(id: UUID(), message: trimmedDraft)
        isBusy = true
        withAnimation(Motion.unfold) {
            items.append(item)
            draft = ""
            errorMessage = nil
        }
        Task {
            do {
                let turn = try await api.send(item.message)
                update(item.id) { $0.turn = turn }
                if let reply = turn.reply { talk(item.id, for: reply) }
                if !turn.changes.isEmpty {
                    savedCount += 1
                    app.entriesChanged()
                }
            } catch {
                // Entries may have been saved before the reply failed, so the other screens load again.
                update(item.id) { $0.sendError = error.localizedDescription }
                app.entriesChanged()
            }
            isBusy = false
        }
    }

    private func reset() {
        guard let api = app.api, !isBusy else { return }
        isBusy = true
        Task {
            do {
                try await api.resetChat()
                withAnimation(Motion.unfold) {
                    items = []
                    errorMessage = nil
                }
            } catch {
                withAnimation(Motion.unfold) { errorMessage = error.localizedDescription }
            }
            isBusy = false
        }
    }

    private func update(_ id: UUID, _ change: (inout Item) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(Motion.unfold) { change(&items[index]) }
    }

    private func load() async {
        guard let api = app.api, !isBusy else { return }
        do {
            let turns = try await api.chat()
            guard !isBusy else { return }
            let known = Dictionary(
                items.compactMap { item in item.turn.map { ($0.id, item.id) } },
                uniquingKeysWith: { first, _ in first }
            )
            withAnimation(Motion.unfold) {
                items = turns.map { Item(id: known[$0.id] ?? UUID(), message: $0.message, turn: $0) }
                errorMessage = nil
            }
        } catch {
            guard !Task.isCancelled else { return }
            withAnimation(Motion.unfold) { errorMessage = error.localizedDescription }
        }
    }

    private func edit(_ entry: Entry) {
        isFocused = false
        app.editor = EditorRequest(target: .edit(entry))
    }

    private func cancel(_ change: Change) {
        guard let api = app.api else { return }
        Task {
            do {
                if change.canUndo {
                    try await api.undo(change)
                } else if let current = change.current {
                    // The entry was edited after the agent saved it, so there is no single change to undo.
                    try await api.delete(current)
                }
                undoneCount += 1
                app.entriesChanged()
            } catch {
                withAnimation(Motion.unfold) { errorMessage = error.localizedDescription }
            }
        }
    }
}

/// What the agent really saved, with the actual date, next to the buttons that correct it.
private struct ChangeRow: View {
    let change: Change
    let edit: (Entry) -> Void
    let cancel: () -> Void

    private var entry: Entry { change.current ?? change.recorded }
    private var isGone: Bool { change.current == nil }

    private var detail: String {
        // The large number is only the day, so name the month unless it is the current one.
        let month = entry.day.firstOfMonth == Day.today.firstOfMonth ? nil : "\(entry.day.month)월"
        let isUpdated = change.action == .update && !change.isUndone
        let parts: [String?] = [month, entry.detail, isUpdated ? "바꿈" : nil]
        return parts.compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        VStack(spacing: 0) {
            Rule()
            HStack(spacing: 14) {
                Text(entry.day.number, format: .number)
                    .font(.system(size: 32, weight: .bold))
                    .tracking(-1.5)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(entry.day.number)))
                    .frame(width: 42, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                        .overlay {
                            // Drawn from left to right when the entry is cancelled.
                            Rule(weight: 1.5)
                                .scaleEffect(x: isGone ? 1 : 0, anchor: .leading)
                        }
                    Text(detail)
                        .font(.subheadline)
                }
                Spacer(minLength: 0)
                actions
            }
            .foregroundStyle(isGone ? .secondary : .primary)
            .padding(.vertical, 9)
            .frame(minHeight: 64)
            Rule(color: .hairline)
        }
        .padding(.bottom, -1)
        .animation(Motion.unfold, value: change)
    }

    @ViewBuilder
    private var actions: some View {
        HStack(spacing: 16) {
            if change.isUndone {
                Text("취소함")
                    .foregroundStyle(.secondary)
            } else if isGone, change.canUndo {
                Button("되돌리기", action: cancel)
                    .frame(minHeight: 44)
            } else if isGone {
                Text("지움")
                    .foregroundStyle(.secondary)
            } else {
                Button("수정") { edit(entry) }
                    .frame(minHeight: 44)
                if change.canUndo || change.action == .create {
                    Button("취소", action: cancel)
                        .foregroundStyle(Color.sunday)
                        .frame(minHeight: 44)
                }
            }
        }
        .font(.subheadline)
        .buttonStyle(.plain)
        .fixedSize()
        .transition(.opacity)
    }
}
