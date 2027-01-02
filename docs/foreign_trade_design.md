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
- Each partner has a **mode**: `sea` or `land` (see "Modes of the partners").

Implementation: `scripts/foreign_partner_manager.gd`, created with the towns of a new game and saved with the game.
The numbers are in `data/game_balance.json`, block `foreign_trade`.

## Modes of the partners: sea and land

Every partner is either a sea partner or a land partner. The mode belongs to the partner, not to
the city: a route takes the mode of its partner, and the carrier, the voyage effects and the
incident chance of the route come from that mode. On an average map there are partners of both
modes, and the player chooses whom to trade with.

- The share of sea partners follows the sea on the map: only the `sea` and `shallow_sea` hexes
  count (lakes do not). The sea share is `count(sea hexes) / all hexes`, and the number of sea
  partners is `round(total × share)`, capped so that at least `foreign_partner_land_min` (2)
  partners stay on land.
- When the city has no land path to the edge of the map (it is walled off by water), there are no
  land partners at all: every partner is a sea one. The path is a flood fill over the non-water
  hexes to any border hex (`MapHelpers.has_land_path_to_edge`).
- The modes are rolled after the names, the pools and the distances, so they do not change the
  other fields of the partners; the partner record keeps `mode` in the save.
- A **land partner is always open**. A **sea partner needs a harbor on the sea coast**: a
  non-decorative `water_body_harbor` improvement on a land hex adjacent to a `sea` hex
  (`CityData.has_sea_harbor`, `MapHelpers.has_sea_harbor`). In the partner list a closed sea
  partner stays visible, disabled, with the reason "A sea partner needs a harbor on the sea coast."
- A route to a sea partner whose harbor is gone finishes its current voyage and is removed when
  the carrier is back in port; a route in port is removed at once. The report of the removal
  carries `closed: "no_harbor"`, and the HUD names the partner.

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
- Cargo capacity applies separately to each direction of a voyage: the carrier loads up to its
  capacity with goods to sell, unloads them at the partner, and loads up to the same capacity
  with goods bought there.
- Routes appear in the "Deals" section of the Trade tab, next to the contracts with the towns.

## Voyages

- A voyage is a batch: the goods are settled when the carrier returns, not as a flow each tick.
- A round trip lasts 5–10 minutes, depending on the distance. Technologies shorten it. The trip
  has two halves of equal length: the carrier goes to the partner (the first half) and comes
  home (the second half); the deal is made at the partner before the return leg.
- A route can be recalled. A route in port is removed at once. A voyage in its first half turns
  back before the partner: it returns home in the time it has already sailed, no trade happens,
  and the route is removed when it docks. A voyage in its second half is already on its way
  home, so the recall only closes the route after this voyage arrives, and the voyage is
  settled as usual.
- The cargo capacity of each direction of a voyage comes from the current carrier of the
  partner's mode (see "Carriers") plus the capacity bonus of that mode (see "Voyages"):
  the baseline sea carrier (galley) carries 100 units per direction per voyage, the baseline
  land one (pack train) 60. The capacity of a voyage is fixed at the departure, like its
  duration and its incident chance.
- Incidents delay a voyage, several times over: the sailing is watched by a few rolls (4 by
  default), each with a base chance of about 35% to catch the carrier in trouble (storms at sea,
  a delay on land). A hit stops the carrier for a share of the sailing time — the progress stands
  still while the repair or the delay runs out, then it goes on; a hit on the last roll is
  waited out before the deal settles. The cargo and the deal are never lost: incidents cost time
  only. The carrier of the mode scales the chance (`incident_chance_factor`: a land carrier meets
  trouble half as often). Technologies reduce the chance per roll, and forecasts that warn of
  the weather early can cut the number of rolls themselves. The route continues on its own, and
  the next voyage starts at once.
- Occupational consumption can carry voyage effects beside the production bonus:
  `voyage_incident_reduction` (an absolute cut of the per-roll incident chance) and
  `voyage_time_reduction` (a fraction cut of the duration). While a shipwright of the
  boatyard or the shipyard is supplied with copper sheets, sea voyages are safer and
  faster; the sheets give the yard no production bonus. Both effects are fixed at the departure
  for the voyage that sails. Technology knowledge adds on top of the supply
  effects: Astronomy's star-wise course cuts both, and the Compass's steady
  bearing cuts the incident chance further (the voyage targets in
  `data/modifiers.json`); the voyage targets also carry the incident-roll
  reduction, a plain count of rolls, and the capacity bonus, a share added to the cargo
  capacity of the mode (the Rolling Mill adds 25% to land carriers, the cargo rounded down).
  A voyage effect carries a `mode` (`sea` when it is
  omitted) and acts on the voyages of that mode only: Astronomy, the Compass and the copper
  sheets leave a land voyage alone. A target without `mode` applies to both modes. A voyage
  modifier may also name the carriers it acts on (`carriers`: carrier ids of the mode) and
  then acts only on them: Vulcanization's solid rubber tyres need wheels, so they name the
  draft wagon (−6% voyage time, −0.02 incident chance), while the wheel-less pack train and
  the steam freight train on iron rails get nothing.
- Land voyages also take the voyage effects of the **road level the city has reached**: the
  highest road level unlocked by its technologies (`GameData.get_max_unlocked_road_level`). The
  road does not have to be built to the city or to the edge of the map: like the rest of the
  distant trade, the land voyage is abstract, so the unlocked road level of the realm is what
  counts. The effects live in `data/roads.json` (`voyage_time_reduction`,
  `voyage_incident_reduction`) and are fixed at the departure like the other effects; the trail
  (level 1, unlocked from the start) has no effect. Sea voyages ignore the roads.

  | Road level | Technology | Voyage time | Incident chance |
  | --- | --- | --- | --- |
  | 1 Trail | — (baseline) | — | — |
  | 2 Cart Road | Wheel | −4% | −0.02 |
  | 3 Paved Roads | Road Paving | −8% | −0.04 |
  | 4 Great Highways | Road Administration | −12% | −0.06 |
  | 5 Post Roads | Postal Service (Renaissance, needs Road Administration) | −16% | −0.08 |
  | 6 Railroad | Railways (Modern, needs Steam Power + Steel Making) | −16% | −0.08 |
- No voyage gives a bonus beyond the normal sale and purchase revenue.

## Carriers

The transport of the distant trade is a **carrier**: a neutral word for a ship at sea and a pack
train on land. The carriers form a progression within each mode: each tier carries more units per
voyage (in each direction) and crosses faster than the one before it. The current carrier of a
mode is the highest tier of `foreign_carriers` in `data/game_balance.json` of that mode whose
technology is unlocked (`CityData.get_foreign_carrier(mode)`); the first tier (an empty `tech`)
is the baseline before any tier technology is researched. The speed is a `time_factor` that
scales the partner's round trip (below 1 is faster, above 1 is slower), multiplying on top of the
voyage time reductions of that mode (Astronomy and the supplied professions). A departure fixes
the carrier, the duration and the incident chance of that voyage, so researching a new technology
at sea affects the next departure.

| Carrier | Mode | Technology | Carrier good | Wear | Capacity | Voyage time | Incident chance |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Galley | sea | Shipbuilding (Antiquity) | — | — | 100 | 100% (baseline) | 100% |
| Cog | sea | Seagoing Hulls (Medieval, needs Compass + Rope Twisting) | Cog | 1 | 180 | 90% | 100% |
| Galleon | sea | Ocean Galleons (Renaissance, needs Seagoing Hulls) | — | — | 320 | 85% | 100% |
| Steamship | sea | Steam Power (Modern) | — | — | 460 | 80% | 90% |
| Pack train | land | — (baseline) | — | — | 60 | 130% | 50% |
| Draft wagon | land | Horse Collar (Medieval) | Draft Wagon | 1 | 160 | 105% | 55% |
| Freight train | land | Steam Power (Modern) | — | — | 520 | 75% | 45% |

The sea is faster and more capacious, especially in the late game; the land carrier is slower
and smaller but meets trouble less often: `incident_chance_factor` scales the per-roll incident
chance of a voyage of that mode. The land progression has three tiers: the pack train is the baseline,
the draft wagon (Horse Collar, Medieval) is its first upgrade, and the freight train
(Steam Power, Modern) is the last. The Rolling Mill (Renaissance) adds a capacity bonus:
land carriers carry 25% more cargo, which raises the pack train to 75 and the draft
wagon to 200 units per voyage. Vulcanization (Renaissance) gives the draft wagon, the only
animal-drawn carrier with wheels, −6% voyage time and −0.02 incident chance; the wheel-less
pack train and the steam freight train are left alone. The unlocked road
level works on top of the carrier, making land voyages faster and safer (see "Voyages").

The modern carriers both come from Steam Power: the freight train (land) and the
steamship (sea, capacity 460, 80% time, 90% incidents — the first safety step on the sea,
where every sail carrier keeps the full incident chance). The train (520) still beats the
galleon and the steamship, not just the wagon; the Railways technology (`railways`) adds
the railroad road level on top of the land carrier, as the post roads do for the wagon.

### Carrier goods

A tier may be tied to a good of the city: its record in `foreign_carriers` carries `item`
(a product id) and `wear` (units of that good one completed voyage spends, 1 by default).
The cog is built in the shipyard by the shipwright; the draft wagon is built in the
carriage workshop by the coachbuilder. Ten units of the craft make one ship or one wagon,
so a stock of 10 holds 10 voyages; the good has no use other than the distant trade.

- **Availability.** A tier with an `item` is in service only while the technology is
  unlocked and the warehouse holds at least one `wear` of the good (`CityData.is_foreign_carrier_available`).
  `CityData.get_foreign_carrier(mode)` skips the tiers that are not available, so a city
  without a cog falls back to the galley and a city without a draft wagon falls back to the
  pack train; the baseline tiers have no `item` and are always available. The route window
  and the departure both read the same function.
- **Wear.** At the departure the manager puts the voyage's wear aside
  (`ForeignTradeManager._spend_carrier`): the goods leave the warehouse at once and the
  voyage's capacity is read before the wear is spent, so a single cog in stock still sails
  with the cog's 180 units. A voyage that turns back in the first half of its way returns
  the wear to the warehouse with the cargo (`_return_carrier`); a completed voyage keeps it.
  The voyage carries its `carrier_id` and its fixed capacity in the save, so a reload in the
  middle of a voyage returns the wear of a turned-back voyage and spends nothing twice.
- **Exports and imports.** The carrier goods are ordinary products: the partners buy them
  (`ForeignPartnerManager._append_carrier_goods` adds every carrier `item` to the buy pool
  of every partner whose era has reached the good, unless the partner sells it itself — the
  production closure of `TownEconomy.build_pools`). So the city can export its surplus ships
  and wagons, and a partner whose share lets it build them offers them for sale (imports).
- **Tooltip.** The carrier line of the distant-trade section names the wear in its tooltip
  when the tier has an `item` ("%s: spends %d %s per completed voyage").

### Local sea trade

The same sea carriers serve the sea trade routes between the city harbor and coastal towns
(`MapHelpers.find_sea_trade_route`). The throughput of such a route is not fixed: the base
`sea_trade_flow_rate` (60 units/sec) is the rate of the baseline sea carrier, and
`MapHelpers.get_sea_trade_flow_rate()` scales it by the throughput of the best sea carrier
available to the city (`CityData.get_foreign_carrier("sea")`) relative to the baseline
(`capacity / time_factor`). So the galley gives 60 units/sec, a cog in the warehouse doubles
it to 120, and the galleon and the steamship raise it further; a carrier good counts only
while the warehouse holds one voyage's wear of it, and a carrier sent on a distant voyage
stops serving the local routes until it is back or replaced. The sea route keeps competing
with the land road by `avg_speed`: the better carrier makes the sea route win against better
roads. Local trade does not spend wear — the carrier good is only checked for availability.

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
  researched. It holds the "New foreign route" action, the count of the available route slots,
  the carrier of each mode with its cargo per voyage (after the capacity bonus of the mode; the
  tooltip of a land carrier also names the unlocked road level and its voyage effects when the
  level is above the trail), and the rows of the routes. Each row shows
  the partner (its tooltip names the carrier), the state of the voyage with its progress bar,
  the cargo the carrier carries along the route (the sale and purchase lines of the voyage at
  sea, or the planned lines of a route in port) and the "Recall" action. A sea carrier under
  repair shows "Storm damage", a land one "Delayed on the way"; the survived storms / delays on
  the way are counted after the time left.
- While a voyage runs: a timer and a progress bar in the row of the route.
- The recall action of a row follows the half of the voyage: in the first half it turns the
  carrier around, in the second half it only closes the route on arrival; a route already recalled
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
  unlocked by the technology `long_distance_trade`. The balance numbers and the carrier
  progression are in data/game_balance.json, block `foreign_trade`; the data validator checks
  every field of it and that each carrier of a mode carries more, crosses faster and has a lower
  incident chance factor than the one before it of the same mode (scripts/data_validator.gd).
  The voyage modifiers of the technologies (`data/modifiers.json`) and of the supplied
  professions (`data/consumption/consumption_profession.json`) carry the `mode` they act on,
  and a technology modifier may name the carriers it acts on (`carriers`: carrier ids of
  `foreign_carriers`) to act only on them (Vulcanization on the draft wagon). The carrier
  records also name the carrier good (`item`) and its wear (`wear`), both checked by the
  validator.
  The road levels (`data/roads.json`) carry the land voyage effects of the highest unlocked
  road level (`voyage_time_reduction`, `voyage_incident_reduction`, both between 0 and 1,
  checked by the validator as `road_voyage_effect`).
- **Partners.** scripts/foreign_partner_manager.gd generates the partners with the towns of a new
  game: their unique goods, names, voyage times and modes (sea and land, by the sea share of the
  map and the land path of the city to the edge). The count is chosen in the new-game menu
  (`CityData.world_partner_count`, scripts/main_menu.gd). The carrier goods are added to the
  buy pool of every partner (`_append_carrier_goods`, after the pools of the era are built and
  on every `refresh_pools`).
- **Routes and voyages.** scripts/foreign_trade_manager.gd keeps the routes, settles the voyages on
  arrival, rolls the storms of a voyage from the world seed (the rolls, the chance and the
  counts are fixed at the departure, after `CityData.get_voyage_effects`; a hit stops the
  carrier under repair while the repair time runs out, the sailing progress standing still),
  spends the wear of the carrier good at the departure (returned when the voyage turns back),
  and keeps the reputation. `CityData.get_voyage_effects` gathers three sources: the supplied
  professions, the unlocked technology modifiers of the mode (a modifier with a `carriers`
  list is skipped when the current carrier of the mode is not in it),
  and (for land) the
  voyage effects of the highest unlocked road level; `CityData.get_foreign_carrier_capacity` applies the
  capacity bonus of the mode to the current carrier of the mode, and the manager and the
  interface both read the capacity through it. It emits
  `voyage_settled` with the report of an arrival. It is held by the map state (scripts/main_map/state.gd),
  advanced every frame (scripts/main_map.gd) and saved with the game (scripts/SaveManager.gd).
  The halves of a voyage are `PHASE_OUTBOUND` / `PHASE_HOMEWARD` of the route view; a recall in
  the first half sets `recalled` / `turned_back`, shortens `duration` to twice the elapsed time
  and skips the trade on arrival; a recall in the second half only sets `recalled` / `retiring`.
  Incidents never lose cargo: the sale and the purchase always settle and the bought goods
  always reach the warehouse; an incident only costs the repair time. The harbor of the city is
  refreshed on a one-second timer in `advance`, and `create_route` refuses a sea partner without
  a harbor (`get_partner_unavailable_reason`).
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
  turned-back carrier and the storm-delayed purchase),
  tests/test_foreign_routes_ui.gd (the rows of the voyages in the live section, the cargo line,
  the route capacity, the carrier label with the capacity bonus and the road line of its
  tooltip, the shared route-plan window, the language, the return to the city interface
  after the departure and after closing the window, the recall action and the status of the
  voyage halves),
  tests/test_foreign_routes_restore.gd (the whole player path: a staffed market, a route on its
  way, the save, the continue; the route slot and the available-route count are right before the
  first tick, and the route survives the tick), and tests/test_foreign_carriers.gd (the carrier
  progression of both modes, cargo capacity, voyage time, stacking with technology effects, the
  carrier fixed at departure, the land carrier's slower, smaller and safer voyage, the harbor
  gating of a sea route, the localized carrier names and the save round trip; the cog and
  draft wagon tiers and their carrier goods — availability with and without stock, the wear
  spent at departure, returned on a turned-back recall and kept on a completed voyage, one
  unit moving one route at a time, the fallback to the baseline tier; the Rolling Mill
  capacity bonus on land only, the unlocked road-level voyage
  effects with their departure fix, and Vulcanization's effects on the wheeled draft wagon
  only — the wheel-less pack train and the steam freight train get nothing). tests/test_road_levels.gd covers the Post Roads
  level 5 and the Postal Service technology that unlocks it.

## Known gaps

- The interface of the form is only partly checked: the rows and the language are tested
  (test_foreign_routes_ui), the form's controls are checked by hand in the game.
- The numbers (capacity, voyage time, storm chance, the 2% per reputation level and its cap of 50%)
  are the first proposal and are to be tuned with the real game.
