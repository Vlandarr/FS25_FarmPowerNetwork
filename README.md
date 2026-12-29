# Farm Power Network (ADS)

**Farming Simulator 25 · Version 0.1.0.41 · Requires Advanced Damage System**

*Multiplayer is enabled but not tested in-game yet*

Store the electricity your solar panels produce during the day, then use it to charge a vehicle when it returns to the yard at night. You can also run workshop equipment, water greenhouses, offset production costs or sell surplus power.

A small battery cabinet and a hybrid inverter are enough to get started. As your farm grows, you can link inverters to extend coverage or draw on batteries at another yard.

## Your first installation

1. Enable **Advanced Damage System** and **Farm Power Network** for your save. Look for **Power** in the shop and construction menu.
2. For a small workshop, buy a **90 kWh Battery Cabinet** and a **12 kW Hybrid Inverter**. Together they cost $6,500 with the wall mount. A stand adds $150.
3. Take the equipment from the shop to the yard. Install it on foot using the ADS impact wrench. Older ADS versions may prompt you to use empty hands. You can also install this small cabinet and hybrid inverter on suitable flat ground that no farm owns, even if the plot is unavailable for purchase.
4. With empty hands, show the inverter’s range. Place the cabinet and the equipment you want to power inside the 50 m ring. If you want to charge from solar or wind, include the generating equipment in the same network.
5. **New batteries arrive empty.** Wait for your own generation to charge them, or open the cabinet settings and enable grid charging.
6. Open **Farm Power Network** in the shop, just below ADS. Check **Overview** for stored energy and **Inverters** to see which units are connected.

The range ring is visible only to you. In **Game settings → Farm Power Network**, choose whether it stays on for 3, 5 or 10 minutes.

## Choosing storage and inverters

Battery capacity is measured in **kWh**. A load drawing **10 kW** for one hour uses **10 kWh** before any losses.

| Storage | Packs supplied | Coolant capacity | Purchase price |
|---|---|---:|---:|
| 90 kWh Battery Cabinet | 6 × 15 kWh | 10 L | $4,500 |
| 400 kWh Battery Cabinet | 8 × 50 kWh | 30 L | $15,000 |
| 2 MWh Battery Skid | 40 × 50 kWh | 150 L | $70,000 |

**Every inverter can draw from all three storage sizes.** The largest inverter in a linked network determines which batteries wind and solar can charge and whether the network can sell electricity.

| Inverter | Range | Storage it can charge from wind and solar | Can sell | Base price |
|---|---:|---|---|---:|
| 12 kW Hybrid | 50 m | 90 kWh cabinet | No | $2,000 |
| 100 kW String | 100 m | Both cabinets | No | $5,000 |
| 350 kW String | 150 m | Both cabinets and the skid | Yes | $12,000 |

For example, a 12 kW inverter can supply your workshop from a 2 MWh skid. To recharge that skid from a nearby wind turbine, the network needs a 350 kW inverter.

## How power moves between yards

Two inverters link automatically when either one is inside the other’s range. A chain of linked inverters acts as one network. Open **Inverters** in the shop to see the range rings and links on the map.

Equipment draws from local batteries first. If the local batteries reach their reserve or cannot meet demand, batteries on your farm’s other networks can supply the difference through the grid. The batteries and the equipment drawing power each need inverter coverage.

| Where the electricity comes from | Transmission loss | Battery draw to deliver 10 kWh |
|---|---:|---:|
| The same inverter or any linked inverter | 0% | 10 kWh |
| A separate network on the same farm, at any distance | 20% | 12.5 kWh |

Only the electricity that crosses between networks incurs the loss. If a mill needs 10 kWh and its local cabinet supplies 6 kWh, a remote battery supplies the remaining 4 kWh by releasing 5 kWh. The farm uses **11 kWh in total**, and **Lost in transmission** shows 1 kWh.

Charging stationary batteries and selling electricity incur no transmission loss. Vehicle chargers have their own efficiency losses.

## Generating and selling electricity

**Wind and solar** charge compatible batteries in their linked network. A 350 kW inverter lets you sell the surplus. Without a way to store or sell the electricity, unused generation is lost. By default, small solar installations worth up to $40 per hour of full sun on one-day months can sell without an inverter. That threshold is $20 per hour on two-day months.

**Heizo-ePower** ($14,000) turns wood chips or straw into up to 4,032 kWh per month. Both fuels share the same capacity. Tip loose material or drop straw bales onto the rear grate.

**The Used Oil Generator** ($30,000) produces 95 kWh from 8 L of used oil. Its 946 L tank accepts used oil from ADS service equipment. Keep coolant and mixed waste fluids out of the tank.

For either of these two generators, select **Distribute** for electricity in the production menu to charge batteries anywhere on your farm. They can also sell directly without an inverter. Other power-producing facilities, including biogas plants, need a 350 kW inverter in their network to sell and cannot charge batteries under the default rules.

### Battery settings

Open the settings on each cabinet or skid to decide when it charges, how much it keeps and when it sells.

| Setting | Default | What it controls |
|---|---|---|
| Grid charging | Off | Buy electricity at night, at any time or never. |
| Grid charge limit | 50% | Stop buying power at this charge level. |
| Solar, wind and production limit | 100% | Stop charging from these sources at the chosen level. |
| Reserve | 0% | Keep this share of the battery out of normal use. |
| Automatic sales | Off | Sell eligible energy above the level you choose through a 350 kW inverter. |

By default, ADS charges the daytime electricity price for your difficulty setting and half that rate at night. Electricity bought from the grid cannot be resold.

For a solar-powered yard, try charging from the grid at night up to 50%. That leaves half the battery available for the next day’s sunshine.

## What you can power

**ADS equipment** draws from your batteries first. ADS bills the farm for any remaining grid use.

**Electric vehicle chargers** trade efficiency for speed. A charger or tanker-filling pump can use grid power when storage runs short if your farm has an EM-100 or EM-150 within 100 m.

| Charging station | Output | Speed | Charging loss | Price |
|---|---:|---:|---:|---:|
| Electric Charging Station | 54 kW | 1× | 0% | $2,000 |
| Fast Charger | 270 kW | 5× | 5% | $10,000 |
| Ultra Charger | 1,080 kW | 20× | 10% | $25,000 |

**The VPT 750 water pump** ($25,000) fills tankers at 800 L per second and uses 10 kWh per 1,000 L.

**Automatic greenhouse irrigation** requires a pump and greenhouse on the same inverter network or within 100 m of the same EM-100 or EM-150. Each greenhouse receives up to 1,000 L per hour until its water tank is 25% full. Irrigation uses 20 kWh per 1,000 L and draws stored electricity first. If an EM-100 or EM-150 is within 100 m of the pump, the grid supplies the rest and ADS bills the farm. Otherwise, watering waits for the next hourly check.

## Productions and Boost

The host or an administrator can turn on **Enhanced power usage** under **Game settings → Farm Power Network** or on the **Productions** tab. The setting is off by default. When it’s on, stored electricity can cover up to 90% of the normal running costs of facilities within inverter range. The farm pays the balance in cash.

If you have permission to manage productions, select a facility and choose **Normal** or **Boost**. Boost runs active recipes 20% faster and doubles their hourly electricity demand. Facilities that generate electricity cannot use Boost.

| Example mill | Output per hour | Local battery draw per hour | Remote battery draw per hour |
|---|---:|---:|---:|
| Normal | 100 L | 10 kWh | 12.5 kWh |
| Boost | 120 L | 20 kWh | 25 kWh |

Boost pauses when there is too little usable charge above the reserve and resumes automatically once enough energy is available. A stalled recipe uses no extra Boost power. Turning off Enhanced power usage resets boosted facilities to Normal.

## Reading the meters

The **Farm Power Network** shop page has four tabs.

| Tab | What to look for |
|---|---|
| Overview | Check the current charge, then select a use such as vehicle charging or production to see the individual consumers. Transmission losses appear separately when they occur. |
| Power generation | Compare what each source generated, stored, sold directly or left unused. Grid purchases appear separately. |
| Inverters | Select a row or map marker to check connections, local storage and the energy available from other networks after losses. |
| Productions | Check current demand, compare Normal and Boost, and see whether a battery is switched off, disconnected or below reserve. |

Choose **Last full hour**, **Today**, **Yesterday** or **This month** to review energy use. Battery levels always show the current charge. Older saves may include totals from before detailed metering began.

For a quick check in the yard, mount the **EM-150 Power Monitor** ($300) on a wall. Its display covers the whole farm. Open the door and press **MENU** to change the reporting period or **RESET** to return to today.

## Looking after your batteries

Check the air filter, coolant and battery balance at least once a year. Clean the removed filter with the ADS air gun and balance the packs with the ADS battery tester. Coolant normally lasts about 24 months. Switch the unit off before draining or refilling it.

Packs lose capacity with age and use. The weakest pack behind a door limits the others in that group, so replacing one worn pack can restore capacity. Replacement packs come on pallets of one to three. A 15 kWh pack costs $500 and fits the small cabinet. A 50 kWh pack costs $1,500 and fits the larger cabinet or skid.

Packs keep their charge and wear when moved. You can dismantle and relocate a cabinet or skid with its packs installed. **Use up the oil and distribute or sell the electricity before packing up the Used Oil Generator.** Any oil and electricity left inside will be lost.

## License and credits

Farm Power Network is released under the [GNU General Public License v3.0](LICENSE).

The EM-150 Power Monitor is a modified version of the EM-100 from [Advanced Damage System](https://github.com/id577/FS25_AdvancedDamageSystem) by id577 and contributors, also under GPL-3.0. Its model, textures and display were enlarged and changed in December 2026. The files `adsPaintMaskShader.xml` and `em100LcdShader.xml` come from the same project.
