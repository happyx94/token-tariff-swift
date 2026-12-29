extension ModelInfo {
    /// Tokens the prompt can still use before the window is full, keeping `reserveOutput` free for the reply.
    ///
    /// The budget is the smaller of the input limit (when listed) and the context window minus `reserveOutput`.
    /// Nil when the model lists no limits. Never negative.
    public func remainingContext(_ usage: TokenBuckets, reserveOutput: Int = 0) -> Int? {
        guard let budget = promptBudget(reserveOutput: reserveOutput) else { return nil }
        return Swift.max(0, budget - usage.promptTokens)
    }

    /// The share of the prompt budget already used, from 0 up (above 1 when over). Nil when the model lists no limits.
    public func contextUsed(_ usage: TokenBuckets, reserveOutput: Int = 0) -> Double? {
        guard let budget = promptBudget(reserveOutput: reserveOutput) else { return nil }
        if budget <= 0 { return usage.promptTokens > 0 ? .infinity : 0 }
        return Double(usage.promptTokens) / Double(budget)
    }

    /// True once the prompt uses `threshold` (0.8 = 80%) of the budget, a common point to summarize or trim history.
    /// False when the model lists no limits.
    public func shouldCompact(_ usage: TokenBuckets, threshold: Double = 0.8, reserveOutput: Int = 0) -> Bool {
        guard let used = contextUsed(usage, reserveOutput: reserveOutput) else { return false }
        return used >= threshold
    }

    private func promptBudget(reserveOutput: Int) -> Int? {
        let reserve = Swift.max(0, reserveOutput)
        var budgets: [Int] = []
        if let input = limits.input { budgets.append(input) }
        if let context = limits.context { budgets.append(context - Swift.min(reserve, context)) }
        return budgets.min()
    }
}
