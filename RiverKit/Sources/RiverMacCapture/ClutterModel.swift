import Accelerate
import Foundation

struct ClutterModel: Sendable {
    static let embeddingWidth = 512
    static let chunkWidth = embeddingWidth + 30
    static let pageWidth = 9

    struct Verdict: Sendable, Equatable {
        let keep: [Float]
        let oneThing: Float
        let article: Float
    }

    enum Failure: Error {
        case wrongSize(Int)
    }

    private struct Layer: Sendable {
        let weights: [Float]
        let bias: [Float]
        let outputs: Int
    }

    private struct Pass: Sendable {
        let fromInput: Layer
        let fromState: Layer
    }

    private static let entered = 256
    private static let stateSize = 128

    private let enter: Layer
    private let passes: [Pass]
    private let keep: Layer
    private let oneThingHidden: Layer
    private let oneThing: Layer
    private let articleHidden: Layer
    private let article: Layer

    static let bundled = Result { try ClutterModel(contentsOf: Bundle.module.url(forResource: "clutter", withExtension: "bin")!) }

    init(contentsOf url: URL) throws {
        let data = try Data(contentsOf: url)
        var numbers = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }[...]
        let state = Self.stateSize, entered = Self.entered
        let expected = entered * (Self.chunkWidth + 1) + 4 * 3 * state * (entered + state + 2) + (2 * entered + 1)
            + 32 * (entered + Self.pageWidth + 1) + 33 + 32 * (Self.chunkWidth + entered + Self.pageWidth + 1) + 33
        guard numbers.count == expected else { throw Failure.wrongSize(numbers.count) }
        func take(_ count: Int) -> [Float] {
            defer { numbers = numbers.dropFirst(count) }
            return Array(numbers.prefix(count))
        }
        func layer(_ outputs: Int, _ inputs: Int) -> Layer {
            Layer(weights: take(outputs * inputs), bias: take(outputs), outputs: outputs)
        }
        func pass() -> Pass {
            let fromInput = take(3 * state * entered), fromState = take(3 * state * state)
            return Pass(
                fromInput: Layer(weights: fromInput, bias: take(3 * state), outputs: 3 * state),
                fromState: Layer(weights: fromState, bias: take(3 * state), outputs: 3 * state)
            )
        }
        enter = layer(entered, Self.chunkWidth)
        passes = (0..<4).map { _ in pass() }
        keep = layer(1, 2 * entered)
        oneThingHidden = layer(32, entered + Self.pageWidth)
        oneThing = layer(1, 32)
        articleHidden = layer(32, Self.chunkWidth + entered + Self.pageWidth)
        article = layer(1, 32)
    }

    func judge(chunks: [Float], page: [Float]) -> Verdict {
        let count = chunks.count / Self.chunkWidth
        guard count > 0 else { return Verdict(keep: [], oneThing: 0, article: 0) }
        let entered = (0..<count).map { chunk in
            apply(enter, to: Array(chunks[chunk * Self.chunkWidth..<(chunk + 1) * Self.chunkWidth])).map { max($0, 0) }
        }
        var known = entered
        for layer in 0..<2 {
            let forwards = read(known, with: passes[layer * 2], backwards: false)
            let backwards = read(known, with: passes[layer * 2 + 1], backwards: true)
            known = zip(forwards, backwards).map { $0 + $1 }
        }
        let kept = zip(entered, known).map { sigmoid(apply(keep, to: $0 + $1)[0]) }
        var average = [Float](repeating: 0, count: Self.entered)
        for row in known {
            vDSP.add(average, row, result: &average)
        }
        vDSP.divide(average, Float(count), result: &average)
        var told = [Float](repeating: 0, count: Self.chunkWidth)
        for chunk in 0..<count {
            vDSP.add(told, chunks[chunk * Self.chunkWidth..<(chunk + 1) * Self.chunkWidth], result: &told)
        }
        vDSP.divide(told, Float(count), result: &told)
        func answer(_ hidden: Layer, _ last: Layer, to known: [Float]) -> Float {
            sigmoid(apply(last, to: apply(hidden, to: known).map { max($0, 0) })[0])
        }
        return Verdict(
            keep: kept, oneThing: answer(oneThingHidden, oneThing, to: average + page),
            article: answer(articleHidden, article, to: told + average + page)
        )
    }

    private func read(_ rows: [[Float]], with pass: Pass, backwards: Bool) -> [[Float]] {
        let size = Self.stateSize
        var state = [Float](repeating: 0, count: size)
        var out = rows
        for at in backwards ? Array(rows.indices.reversed()) : Array(rows.indices) {
            let input = apply(pass.fromInput, to: rows[at])
            let memory = apply(pass.fromState, to: state)
            for i in 0..<size {
                let reset = sigmoid(input[i] + memory[i])
                let update = sigmoid(input[size + i] + memory[size + i])
                let fresh = tanh(input[2 * size + i] + reset * memory[2 * size + i])
                state[i] = (1 - update) * fresh + update * state[i]
            }
            out[at] = state
        }
        return out
    }

    private func apply(_ layer: Layer, to input: [Float]) -> [Float] {
        var out = [Float](repeating: 0, count: layer.outputs)
        vDSP_mmul(layer.weights, 1, input, 1, &out, 1, vDSP_Length(layer.outputs), 1, vDSP_Length(input.count))
        vDSP.add(out, layer.bias, result: &out)
        return out
    }

    private func sigmoid(_ value: Float) -> Float {
        1 / (1 + exp(-value))
    }
}
