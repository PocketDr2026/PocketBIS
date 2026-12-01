-- TEST-ONLY gear data. These item IDs and names are synthetic placeholders (900000+
-- range, "Fixture" names) used to exercise the schema and UI. They are NOT real
-- recommendations and are never loaded by the addon in the game.
Fixture = {}

function Fixture.ValidDB()
  return {
    schemaVersion = 1,
    dataVersion = "test-fixture",
    sources = {
      fixture = { name = "Test fixture", license = "test-only synthetic data", retrieved = "2026-11-19" },
    },
    entries = {
      PRIEST = {
        shadow = {
          Horde = {
            ["21-25"] = {
              Head = { itemID = 900001, name = "Fixture Hood", sourceRef = "fixture", verified = "2026-11-19",
                       source = { type = "dungeon", instance = "Fixture Keep", boss = "Fixture Boss", zone = "Fixture Zone" },
                       alternatives = { { itemID = 900002, name = "Fixture Cap", source = { type = "vendor", npc = "Fixture Vendor", zone = "Fixture Town" } } } },
              Chest = { itemID = 900003, name = "Fixture Robe", sourceRef = "fixture", verified = "2026-11-19",
                        source = { type = "quest", questName = "Fixture Quest", questID = 1, zone = "Fixture Zone" } },
            },
          },
          Both = {
            ["21-25"] = {
              Neck = { itemID = 900004, name = "Fixture Pendant", sourceRef = "fixture", verified = "2026-11-19",
                       source = { type = "crafted", profession = "Jewelcrafting", skill = 100 } },
            },
          },
        },
      },
    },
  }
end

Fixture.ITEMS = {
  [900001] = { name = "Fixture Hood", quality = 3, icon = 1001, itemLevel = 25 },
  [900002] = { name = "Fixture Cap", quality = 2, icon = 1002, itemLevel = 22 },
  [900003] = { name = "Fixture Robe", quality = 3, icon = 1003, itemLevel = 25 },
  [900004] = { name = "Fixture Pendant", quality = 2, icon = 1004, itemLevel = 24 },
  [900010] = { name = "Fixture Old Hat", quality = 1, icon = 1010, itemLevel = 12 },
}
