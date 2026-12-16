import Foundation

extension ProjectSettingTransfer {
    /// A named recipe and the current controls can differ. Keep the saved
    /// definition for Reload and transfer the controls separately, so an
    /// intentional temporary change to the selected recipe survives too.
    static func captureRecipe(in values: inout [String: Any], from defaults: UserDefaults) throws {
        values.removeValue(forKey: SavedAnalysisRecipe.key)
        guard let name = values[SavedAnalysisRecipe.selectedKey] as? String, !name.isEmpty else { return }
        let recipes = SavedAnalysisRecipe.decode(defaults.data(forKey: SavedAnalysisRecipe.key))
        if let selected = recipes.first(where: { $0.name == name }) {
            values[SavedAnalysisRecipe.key] = try JSONEncoder().encode([selected])
        }
        // Leave a missing name in the review. The user can still choose
        // another section without having to reopen the source project.
    }

    /// Only one named dependency belongs in a transfer. Never accept a
    /// complete library or carry unknown fields through to a template.
    static func checkedRecipe(in values: inout [String: Any]) throws {
        guard let data = values[SavedAnalysisRecipe.key] as? Data else { return }
        let recipes = SavedAnalysisRecipe.decode(data)
        guard recipes.count == 1, let selected = recipes.first,
              selected.name == values[SavedAnalysisRecipe.selectedKey] as? String else {
            throw TimelineFailure.invalid("The saved analysis recipe doesn’t match the selected recipe.")
        }
        values[SavedAnalysisRecipe.key] = try JSONEncoder().encode([selected])
    }

    /// Preserve every receiving recipe, including a locally edited copy
    /// with the same identifier. Repeating the transfer reuses the first
    /// equivalent entry and doesn't grow the library.
    static func mergeRecipe(in incoming: inout [String: Any], into defaults: UserDefaults) throws {
        let key = SavedAnalysisRecipe.key
        guard let recipe = SavedAnalysisRecipe.decode(incoming[key] as? Data).first else { return }
        let current = defaults.data(forKey: key)
        var existing = SavedAnalysisRecipe.decode(current)
        if let current, !current.isEmpty {
            guard let saved = try? JSONDecoder().decode([SavedAnalysisRecipe].self, from: current), saved == existing else {
                throw TimelineFailure.invalid("The saved analysis recipes in this project can’t be read.")
            }
        }
        var label = recipe.name
        var index = 2
        while let other = existing.first(where: { $0.name.localizedCaseInsensitiveCompare(label) == .orderedSame }) {
            if other.value == recipe.value {
                incoming[SavedAnalysisRecipe.selectedKey] = other.name
                incoming[key] = current
                return
            }
            label = recipe.name + " (" + String(index) + ")"
            index += 1
        }
        let id = existing.contains { $0.id == recipe.id } ? UUID() : recipe.id
        existing.append(SavedAnalysisRecipe(id: id, name: label, value: recipe.value))
        let next = try JSONEncoder().encode(existing)
        guard SavedAnalysisRecipe.decode(next) == existing else {
            throw TimelineFailure.invalid("The selected analysis recipe couldn’t be added to this project.")
        }
        incoming[SavedAnalysisRecipe.selectedKey] = label
        incoming[key] = next
    }
}
