-- DungeonMaps data: the static tooltip text for the custom map items.
-- The server owns their behavior; the client add-on owns the item and spell
-- tooltip text so future map modifiers can be appended in the same place.

DungeonMapsData = {
    items = {
        [92000] = {
            name = "Dungeon Map: The Deadmines",
            use = "Use: Dungeon Map",
            description = "Opens a fresh instance of The Deadmines for the party.",
            extraLines = {},
        },
        [92001] = {
            name = "Return to Original Location",
            use = "Use: Return to Original Location",
            description = "Returns you to the location stored when your dungeon map was used.",
            extraLines = {},
        },
    },
}
