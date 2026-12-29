# Foreign Trade — design

Foreign trade connects the city to **foreign partners**: named trading markets that exist
outside the map. They have no hexes, no roads and no sea routes. The mechanic is opened by
the technology `long_distance_trade` (Foreign Trade, Antiquity).

## Partners

- All partners are created at the start of a new game, like the towns on the map.
- Their number is a new-game setting: default 6, range 4–12.
- Each partner has a virtual production, generated from the catalogue of production chains
  with the world seed, the same way as the dynamic pools of the towns. No manual data.
- Its sell pool holds the unique raw resources (see below) and the products made from them.
  Its buy pool is built from the inputs of the chains it does not produce itself.
- Each partner has a distance, also generated from the seed. The distance sets the voyage time.

Implementation: `scripts/foreign_partner_manager.gd`, created with the towns of a new game and saved with the game.
The numbers are in `data/game_balance.json`, block `foreign_trade`.

## Unique resources

A resource is **unique** when it lies outside every influence ring of every town on the map.
Whether a town buys it does not matter: a resource bought by a town is still unique,
because no town produces it.

## Prices

- A partner buys any raw resource and any product (local or unique) at **2× the local price**,
  within its buy pool.
- A partner sells only unique raw resources and the products made from them.
- Reputation changes the price in both directions: the buy price falls and the sell price rises
  as reputation grows.
- The base of every price is the price of the quality the partner holds the good at
  (`GameData.get_price_for_quality`, as in the towns), in both directions.
- The city's modifiers of the trade are the same as in the towns:
  - a partner pays the city with `CityData.get_trade_sell_price_multiplier`: the trade
    specialization, the fame of the good and the Banking bonus to the external trade income;
  - the city pays a partner with the trade specialization of its purchases
    (`trade_buy_price`), as the towns' sale column does.

## Reputation

- One reputation track, shared by all partners.
- It grows with the total volume of goods traded with any partner: 1000 units per level.
- It has a high ceiling, reached only in the late game.
- It affects prices only. It does not unlock goods or change voyages.

## Routes

- A route is a standing deal with one partner, set up once by the player and repeated automatically.
- A route is a list of goods. Each good has a direction: sell to the partner, or buy from it.
  Buying a single good is a route with one line.
- Cargo capacity applies separately to each direction of a voyage: the vessel loads up to its
  capacity with goods to sell, unloads them at the partner, and loads up to the same capacity
  with goods bought there.
- Routes appear in the "Deals" section of the Trade tab, next to the contracts with the towns.

## Voyages

- A voyage is a batch: the goods are settled when the vessel returns, not as a flow each tick.
- A round trip lasts 5–10 minutes, depending on the distance. Technologies shorten it. The trip
  has two halves of equal length: the vessel sails to the partner (the first half) and comes
  home (the second half); the deal is made at the partner before the return leg.
- A route can be recalled. A route in port is removed at once. A voyage in its first half turns
  back before the partner: it returns home in the time it has already sailed, no trade happens,
  and the route is removed when it docks. A voyage in its second half is already on its way
  home, so the recall only closes the route after this voyage arrives, and the voyage is
  settled as usual.
- The cargo capacity of each direction of a voyage comes from the current vessel (see "Vessels");
  the first vessel (galley) carries 100 units per direction per voyage.
- Storms delay a voyage, several times over: the sailing is watched by a few rolls (4 by
  default), each with a base chance of about 35% to catch the vessel in bad weather. A hit
  stops her under repair for a share of the sailing time — the progress stands still while
  the repair runs out, then she sails on; a hit on the last roll is repaired in the partner's
  port before the deal settles. The cargo and the deal are never lost: storms cost time only.
  Technologies reduce the chance per roll, and forecasts that warn of the weather early can
  cut the number of rolls themselves. The route continues on its own, and the next voyage
  starts at once.
- Occupational consumption can carry voyage effects beside the production bonus:
  `voyage_incident_reduction` (an absolute cut of the per-roll storm chance) and
  `voyage_time_reduction` (a fraction cut of the duration). While a boatyard's
  boatbuilder is supplied with copper sheets, voyages are safer and faster; the
  sheets give the yard no production bonus. Both effects are fixed at the departure
  for the voyage that sails. Technology knowledge adds on top of the supply
  effects: Astronomy's star-wise course cuts both, and the Compass's steady
  bearing cuts the storm chance further (the voyage targets in
  `data/modifiers.json`); the voyage targets also carry the storm-roll
  reduction, a plain count of rolls.
- No voyage gives a bonus beyond the normal sale and purchase revenue.

## Vessels

The transport ships of the distant trade form a progression: each tier carries more units per
voyage (in each direction) and crosses faster. The current vessel is the highest tier of
`foreign_vessels` in `data/game_balance.json` whose technology is unlocked (`CityData.get_foreign_vessel`);
the first tier is the baseline before any tier technology is researched. The speed is a
`time_factor` that scales the partner's round trip, multiplying on top of the voyage time
reductions from Astronomy and supplied professions. A departure fixes the vessel and the
duration of that voyage, so researching a new technology at sea affects the next departure.

| Vessel | Technology | Capacity | Voyage time |
| --- | --- | --- | --- |
| Galley | Shipbuilding (Antiquity) | 100 | 100% (baseline) |
| Cog | Seagoing Hulls (Medieval, needs Compass + Rope Twisting) | 180 | 90% |
| Galleon | Ocean Galleons (Renaissance, needs Seagoing Hulls) | 320 | 85% |

Steamship and container ship are deliberately deferred until the technology tree approaches
steam power and industrial shipping.

Vessels are types derived from technologies, not objects in the game: there is no construction,
upkeep or separate ship loss. The data layout keeps the door open for those without changing
the save format.

## Trader and route slots

- The recipe "Foreign Trade" (`long_distance_trade`) runs in the Market, performed by a trader.
- One trader on that recipe provides one route slot. The slot is in use while the trader performs the recipe.
  The Joint-Stock Company technology lets each trader run one additional route at a time. Banking gives
  every Market a second trader place; it can stay on internal market trade or run a voyage.
- When the trader is taken off the recipe, the current voyage is completed, the route is removed,
  and the goods not yet loaded return to the warehouse. The route must be created again when the trader returns.

## Interface

- The foreign trade column of the Trade tab is split into three sections: "Trade deals" (the
  contracts and deliveries with the towns), "Local trade partners" (the towns discovered on the
  map) and "Distant trade partners" (the routes to the partners beyond the map).
- The section "Distant trade partners" appears after the technology `long_distance_trade` is
  researched. It holds the "New foreign route" action, the count of the available route slots and
  the rows of the routes. Each row shows the partner, the state of the voyage with its progress
  bar, the cargo the vessel carries along the route (the sale and purchase lines of the voyage at
  sea, or the planned lines of a route in port) and the "Recall" action.
- While a voyage runs: a timer and a progress bar in the row of the route.
- The recall action of a row follows the half of the voyage: in the first half it turns the
  vessel around, in the second half it only closes the route on arrival; a route already recalled
  or closing after its voyage cannot be recalled again. The status of the row names the half
  ("To partner" / "Homeward") and a recalled voyage ("Recalled: returning home").
- On arrival: a notification with the goods sold and bought and the revenue earned.
- Confirming the departure closes the partner window and returns the player to the city interface on
  the Trade tab, "Distant trade partners" section, where the new route is listed. Closing the window
  with its close button or Esc does the same when the window was opened from the city interface; a
  window opened from the map closes back to the map.

## Open questions

- A partner gets no unique resource when there are fewer of them than partners. Such a partner is created, but empty.
  Whether that is acceptable is to be decided once the real numbers of a map are known.
- Partner names come from the city names pool, so they can repeat the names of other settlements on other maps.

- Values of the technologies: voyage time, capacity, storm chance and roll count, price effects.
- Balance of the 2× price against the existing trade bonuses (for example the Foreign Trade specialisation, +10% sale price).
- The product-scoped part of the `trade_buy_price` bonus is not applied to purchases from partners (nor to the towns' sale column yet).

## Implementation

What is in the game now, and where it lives.

- **Data.** The recipe `foreign_market_trade` (data/crafts/pseudo.json) runs in the market and is
  unlocked by the technology `long_distance_trade`. The balance numbers and the vessel progression
  are in data/game_balance.json, block `foreign_trade`; the data validator checks every field of it
  and that each vessel carries more and crosses faster than the one before it
  (scripts/data_validator.gd).
- **Partners.** scripts/foreign_partner_manager.gd generates the partners with the towns of a new
  game: their unique goods, names and voyage times. The count is chosen in the new-game menu
  (`CityData.world_partner_count`, scripts/main_menu.gd).
- **Routes and voyages.** scripts/foreign_trade_manager.gd keeps the routes, settles the voyages on
  arrival, rolls the storms of a voyage from the world seed (the rolls, the chance and the
  counts are fixed at the departure, after `CityData.get_voyage_effects`; a hit stops the
  vessel under repair while the repair time runs out, the sailing progress standing still),
  and keeps the reputation. It emits
  `voyage_settled` with the report of an arrival. It is held by the map state (scripts/main_map/state.gd),
  advanced every frame (scripts/main_map.gd) and saved with the game (scripts/SaveManager.gd).
  The halves of a voyage are `PHASE_OUTBOUND` / `PHASE_HOMEWARD` of the route view; a recall in
  the first half sets `recalled` / `turned_back`, shortens `duration` to twice the elapsed time
  and skips the trade on arrival; a recall in the second half only sets `recalled` / `retiring`.
  Storms never lose cargo: the sale and the purchase always settle and the bought goods
  always reach the warehouse; a storm only costs the repair time.
- **Slots.** `CityData.foreign_trade_slots` counts the staffed foreign-trade places that run the recipe,
  one slot each (a Market has two places once Banking is researched). A route over the limit is retired: the
  voyage at sea completes, then the route is removed.
  A route that is leaving keeps its position until it has arrived, so the next route of the trader
  waits for it (create_route refuses it); a new route never sits behind a leaving one. After a load
  the count is rebuilt from the saved assignments (`CityData.recalculate_foreign_trade_slots`)
  before the first city tick, so the route manager's limit and the "Available trade routes" label
  are right as soon as the map opens.
- **Interface.** The routes are rows of the "Distant trade partners" section
  (scripts/external_trade_tab.gd), with the cargo of the voyage, the progress of the voyage and
  the "Available trade routes" count; the section button is hidden until `long_distance_trade` is
  researched. "New foreign route" opens the shared trade window in foreign-partner mode, where
  goods are staged into a route plan and the departure confirmation creates the route; every entry
  of the partner dropdown carries the round-trip voyage time of that partner before the route
  exists, and the button is disabled with a reason tooltip while no free route slot exists. Every
  row of both columns of that window carries the partner's quality stars (the level its prices
  are settled at) with a tooltip naming the level; the city-warehouse breakdown marker stays in
  the local town window. "Recall" removes a route and returns its goods to the warehouse. The
  bridge to the map is in scripts/main_map/windows.gd: `_on_foreign_route_requested` remembers the
  section the window was opened from, and closing the window (or confirming the departure) brings
  the city back through `open_city_trade` on the Trade tab, "Distant trade partners" section.
- **Tests.** tests/test_foreign_partners.gd (generation, the pools of the era, the names),
  tests/test_foreign_trade.gd (refusals, prices, storm delays, reputation, slots, reports, save
  round trip, recalls in port, in the first half and in the second half, the storm-delayed
  turned-back vessel and the storm-delayed purchase),
  tests/test_foreign_routes_ui.gd (the rows of the voyages in the live section, the cargo line,
  the route capacity, the shared route-plan window, the language, the return to the city interface
  after the departure and after closing the window, the recall action and the status of the
  voyage halves),
  tests/test_foreign_routes_restore.gd (the whole player path: a staffed market, a route on its
  way, the save, the continue; the route slot and the available-route count are right before the
  first tick, and the route survives the tick), and tests/test_foreign_vessels.gd (the vessel
  progression, cargo capacity, voyage time, stacking with technology effects, the vessel fixed
  at departure, and the save round trip).

## Known gaps

- The interface of the form is only partly checked: the rows and the language are tested
  (test_foreign_routes_ui), the form's controls are checked by hand in the game.
- The numbers (capacity, voyage time, storm chance, the 2% per reputation level and its cap of 50%)
  are the first proposal and are to be tuned with the real game.
