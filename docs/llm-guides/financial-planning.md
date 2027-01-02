# Working with financial planning

Reference for changes to planning mode and the retirement planner behind it.
Covers what is built, how a plan becomes a projection, the rules that hold it
together, and the figures that go out of date.

Update this guide in the same pull request as the change it describes,
[Current status](#current-status) included.

## Current status

As of January 1, 2027, the planner includes a searchable real asset picker, planned purchases, savings priorities, glide paths and expense-level flexibility. Everything here is behind the [preview-feature gate](gating-a-preview-feature.md).

| Area | Built | Not built |
| --- | --- | --- |
| Planning mode | Everyday/Planning switch, and a menu with the plan's steps (Overview, Milestones, Income, Expenses, Assets, Flows, Compare) under one heading, pages for Chance of success, Taxes, and Growth and inflation beside them, an Optimize group with Tax strategy, Roth conversions, Drawdown and Gain harvesting in it, and the plans at the bottom; an expense, income, account, property or milestone opens beside its chart in a shared panel with collapsed settings and summaries | |
| Net worth | Savings, property, vehicles and debts projected together, including future property, vehicle and other purchases, rental income, value limits, loans, ownership costs, sales and replacements | Selling an existing Everyday asset |
| Plans | Several named plans, copies, a What If draft, two plans compared | |
| Setup | People with month and year of birth from the planning date menu, work, taxes, accounts, growth, income, spending and retirement, one screen each | |
| Changing a plan | Live previews with the saved plan dashed behind, undo and keep, and a draggable retirement marker. Stream menus share a local date picker template. Topic pages skip unused stream summaries. | |
| Income and spending | Collapsed settings with summaries, salary bonuses in money or percent, raises, part-time years that can start and end with a milestone, repeating and one-time amounts, essential, partially flexible and discretionary recurring expenses, contributions from pay to several accounts with the employer's part, yearly U.S. or own limits and Roth choices, a Social Security estimate, an estimated price for marketplace insurance and Medicare | Spousal and survivor benefits; contributions with dates of their own |
| Milestones | Income, spending, planned purchases and the years of a tax strategy that move with them. By date, age, another milestone, or an amount, including one account's balance; a move can change the state and city that tax the plan | |
| Accounts | Growth rates by account type, then growth, fee, access rules, owner, cost basis and dividends for each account, and its balance over time. Optional stock, bond and cash glide path | Independent bond market shocks |
| Withdrawals | Configurable withdrawal order, ordered cash and taxable account balance targets, a destination for remaining savings and a yearly savings and withdrawals chart | |
| Taxes | U.S. federal, payroll, state and local brackets, required withdrawals, yearly tax on interest and dividends, and each year's rates and filled brackets, for plans in dollars | Other countries' brackets |
| Health insurance | The marketplace subsidy and Medicare's surcharges from each year's income, on lines with those presets, in dollars | Medicaid, premiums of a chosen plan |
| Tax strategy | Roth conversions, pre-tax withdrawals held back and gains harvested, up to a federal bracket, a Medicare surcharge, a multiple of the poverty level or a set income, with further limits, years that go by age or follow milestones, and yearly caps; set up step by step, from a list of common ones, or by a search of four depths over them and the withdrawal order for one of seven goals; its own page with what it changes by year, over the plan and in each account; a page for each part with its settings, the accounts it draws on and what it changes alone, and on Drawdown the withdrawal order; opened as a What If | Spending by a withdrawal rule such as 4% |
| Estate | What is left at the end of the plan after debts, heirs' tax, costs, charity and federal estate tax, and in the comparison of two plans | State estate tax, trusts, tax on a home's gain |
| Risk | Simulated markets, chance of success, worst-first stress test, likely range on the chart, optional withdrawal cuts after losses capped by each expense’s flexible share | |

There is no API endpoint or assistant function for plans.

## Planning upgrade checks

Run `bin/rails db:migrate:status` in the intended environment and apply outstanding migrations with `bin/rails db:migrate` using the [development guide](development.md). Rails skips applied versions.

| Version | Change | Check after upgrading |
| --- | --- | --- |
| 20261231190000 | Planned purchases | Add a financed purchase in Assets, copy the plan and verify that changing the sale date affects only the copy. |
| 20261231200000 | Ordered savings targets | In Flows, fill two targets in order and verify the surplus destination. |
| 20261231210000 | Expense flexibility | Check that an older expense shows Plan default and a new recurring expense starts as Essential. Save a partial share and reopen it. |
| 20270101160000 | Purchase assumptions | Search for a rental, change financing, select a sale and repeat it. Check that a copy has independent settings. |
| 20270101200000 | Purchases that follow milestones | Buy something with a milestone, move the milestone and verify that the purchase moves in Assets. |
| 20270101210000 | Tax strategies that follow milestones | Start conversions with a milestone, move the milestone and verify that the years of conversions move. Do the same in a What If, then keep it. |
| 20270102120000 | Salary bonuses | Set a percentage bonus, change base pay and check the projected income. Exclude bonuses under Contributions and check that gross pay stays the same. |

Advanced allocation and the plan-wide withdrawal cut reuse existing settings. Verify that switching off advanced allocation restores simple rates and that a zero withdrawal cut leaves simulated withdrawals unchanged. Compare the base projection before and after classifying an expense. Only the simulated outcomes should change.

## How a plan is calculated

```text
RetirementPlan::Setup                     answers from the setup screens → a saved plan
        ↓
RetirementPlan                            settings, streams, milestones, funding accounts
  #simulation_inputs                      reads the database, converts currencies
        ↓
RetirementPlan::Timeline.simulate         settles when milestones happen, earliest first
        ↓
RetirementPlan::Simulation                one row per calendar year to the end age, moved month by month
  ├─ Savings                              what a year puts away, for a plan without its own income
  ├─ PaySavings → ContributionLimits      what pay puts into retirement accounts, within the yearly limits
  ├─ Stretch                              months in a row that move the same money
  ├─ AccountPool → Walk                   which account money leaves, grows in, goes into
  ├─ TaxedFlows → Taxes                   the year's tax, withdrawals included
  └─ AccountLedger                        one record a year of all of it, by account
        ↓
RetirementPlan::Outlook                   what a page shows, for one reference date
  ├─ NetWorth, AccountProjection          the same path as whole net worth, or by account
  └─ Milestones                           progress to the FI number, and Coast FI

RetirementPlan::MonteCarlo                replays the simulation's flows under random returns
  └─ MonteCarloCache                      keeps the result under a digest of every input
```

Within a year, money moves every month. As a month starts, required withdrawals
come out first, then what else the month needs. What is left grows and fees come
off, and savings go in as the month ends, with what it didn't need of a required
withdrawal. Every month is a twelfth of a year. The first year counts only the
part of it left from the reference date.

A year is one or more `RetirementPlan::Stretch`es: runs of months that all move
the same money, so a year of retirement has two when it starts mid-year.
`AccountPool::Walk` works the months of a stretch out together, by formula, and
only takes a month on its own when an account runs out in it.

Some things stay yearly: the tax bill (worked out for the year, paid evenly over
it), the size of a required withdrawal, inflation and raises (each January), and
the return a simulated market draws, which is spread over the year's months.
A line of income or spending runs from the start of one month to the end of
another, blank for January and December, and a one-off is paid as its month
starts. `Simulation#spans_of` splits a year wherever one of them changes, so each
span's months are alike. A bill paid once a year is a one-off that repeats every
year.

A milestone happens in a month. A date does as its month starts, an age in the
month of birth, and retirement in the month of its date. An amount is checked at
each month's end (`Simulation#real_value_in`, `AccountProjection#real_balance_in`
and `NetWorth#beside_savings_in`), and what is tied to it moves from the next
month. `RetirementPlan::Timeline` counts months from the year 0 to compare and
move them (`.month_at`, `.date_of`). Offsets are in years, and "the year after"
is twelve months later.

Rows are still years, for the chart and the table. `Simulation#months_in` gives a
year's row month by month, which choosing the year in the savings chart shows
(`RetirementPlansController#months`).

The built-in FI milestones and Coast FI are checked at each month's end too
(`Simulation#real_values`). Whole years remain for the year simulated markets
reach the success target (`MonteCarlo#confident_year`), the ages a page shows (the one someone turns that year) and
the ages tax and required withdrawals go by.

A month of birth, blank for January and asked for by the setup and the planner's
inputs, sets the month an account opens in and the
month a new plan retires in. The pool says which months accounts open in
(`AccountPool#openings_in`), and a stretch ends before each.

A traditional plan (`mode: "traditional"`) retires on its date. A FIRE plan
(`mode: "fire"`) asks `RetirementPlan::Solver` for the earliest month the money
lasts from to the end age: it tries each whole year, then the months of the year
before the first that lasts.

## Key files

Model layer, in `app/models/retirement_plan/` beside `app/models/retirement_plan.rb`:

- `simulation.rb`, `timeline.rb`, `savings.rb`, `solver.rb`: the projection.
- `stretch.rb`, `account_pool/walk.rb`: how months in a row change a balance, and a year of them account by account.
- `type_growth.rb`, `account_growth.rb`, `account_pool.rb`, `account_setting.rb`, `account_suggestion.rb`: accounts on their own terms.
- `account_roles.rb`, `net_worth.rb`, `account_projection.rb`: the part each account plays, and the path by account.
- `taxes.rb`, `taxes/tables.rb`, `bracket_taxes.rb`: what a household owes.
- `health_costs.rb`: what income adds to the price of health insurance or takes off; `premium_estimate.rb` what a line for it starts at.
- `withdrawal_order.rb`: which type of money pays first.
- `tax_strategy.rb`: what income to fill up to, the limits on it, and what is done up to there; `tax_strategies.rb` a plan's own, `strategy_windows.rb` when it and its parts start and stop, and `common_strategies.rb` the ready-made ones. `AccountLedger` carries it out, inside the year that settles its tax.
- `optimizer.rb`: searches for the best one, a part at a time with `#advance`, and works out how much of its gain is only from unspent required withdrawals sitting in an account that grows less (`#idle`). `optimizer_cache.rb` runs a few seconds of it for each request and keeps the tries, so a page that asks again goes on from there and no background job is needed. Every try is compared with the plan without a strategy.
- `strategy_path.rb`: each of its `METRICS` by year and over the plan under one strategy, for `StrategyImpactComponent` and `StrategyEffectsComponent` on Tax strategy and `StrategyChartComponent` on Compare. Years past the limit count only for a strategy that holds withdrawals back. `Optimizer#path_of` and `Comparison::Side#path` give one; the cache holds none.
- `estate.rb`: what the plan leaves behind; `estate_terms.rb` the rates a plan takes off it.
- `account_cost.rb`: how much of an investment account is cost, from its holdings.
- `required_withdrawals.rb`: what has to come out of pre-tax accounts, by age.
- `account_ledger.rb`: one record a year of what each account gave, how it was taxed and what was left.
- `taxed_flows.rb`, `taxed_savings.rb`: tax on what leaves the accounts.
- `stream.rb`: a line of income or spending. `preset.rb` is what a line can be, such as travel, with its group, icon and usual dates. `line_years.rb` is what each comes to in every year.
- `contribution.rb`: what goes from an income into one account. `pay_savings.rb` works out a year of them, and `contribution_limits.rb` the most that can go in.
- `milestone.rb`, `milestone_criterion.rb`: milestones the user adds. `milestones.rb` is the built-in FI ones.
- `monte_carlo.rb`, `account_replay.rb`, `monte_carlo_cache.rb`: simulated markets.
- `inputs.rb`: changes made in the planner's panel, for a preview or a save.
- `variants.rb`, `comparison.rb`: several plans and What If drafts.
- `setup.rb`, `setup/`: the new-plan screens.
- `social_security.rb`: the benefit estimate.

Controllers and routes:

- `app/controllers/planning/`: overview, income, expenses, assets, belongings (what is owned or owed beside the savings, added and changed in a panel), homes, flows, accounts, account settings, milestones, plans, What If, comparison and setup.
- `app/controllers/retirement_plans_controller.rb`, `retirement_plans/streams_controller.rb`: the planner page and its lines. With a `topic`, the planner is the page for its chance of success, taxes or growth.
- `app/controllers/concerns/planning_modeable.rb`: which mode a page shows in.
- `app/controllers/concerns/retirement_plan_scoped.rb`: which plan a page works on.
- `app/controllers/concerns/planning_section.rb`: a step with a list beside a chart.
- `config/routes.rb`: `resource :retirement_plan` and `namespace :planning`.

Views and JavaScript:

- `app/models/retirement_plan/belonging.rb`: a property, vehicle, valuable or debt as Planning adds and changes it. It is saved as an account, and has the icon, group and color every planning page shows it with. `Outlook#net_worth(changed:)` draws one that isn't saved.
- `app/components/retirement_plans/`: charts, milestones, taxes, comparison and simulated markets. `SectionComponent` is the layout every step with a list beside a chart shares, and draws the same items as cards under the overview's chart. `PanelComponent` is one of its items opened in place of the list: rows, and a section for each further step that unfolds where it is. Given a `dialog`, the same form fills that instead. `TimelineComponent` is when an item starts and ends, as handles that snap to milestones: a drag goes by whole years. `MomentMenuComponent` is the one menu for when something is, and every month chosen in Planning goes through it, the planner's panel beside its year sliders and the purchase of something owned included: a search that also takes an age or a date, now or never where that applies, the milestones with their months, a month picked by its year, an age, and a new milestone. Its hidden fields hold the choice, and the `moment-menu` controller says `moment-menu:changed` for the form and any timeline to follow. Given an `anchor` field a milestone is followed, and otherwise its month is copied. Birth months, the retirement age and its month, and settings that are ages keep their own fields. `NumberFieldComponent` is an amount or a percentage, with arrows that change it by a step that suits its size. `DialogPanelComponent` is the popup for adding something in steps: a header with its icon and name, a body that scrolls, and Cancel beside the button that saves. `ChooserComponent` lists what can be added, with an optional search. Income, expenses, milestones, assets and debts are added in a popup over the page and changed beside its chart. `plan_dialog?` tells `new` which to draw, so its address still opens as a page. In the popup a preview brings the figures without the chart.
- `app/views/planning/`, `app/views/retirement_plans/`, with the planner's panel in `inputs/` and its fields in `PlanInputsHelper`.
- `app/views/layouts/shared/_mode_switch.html.erb`, `_planning_sidebar.html.erb`; `_planning_steps.html.erb` for the steps on a phone; `ApplicationHelper#planning_nav_items` for the menu.
- `app/javascript/controllers/`: `plan_setup*`, `plan_inputs`, `projection_chart`, `milestone_form`, `contribution_form`, `account_setting_form`, `retirement_stream_form`, `plan_timeline`, `number_step` and `tax_home` controllers.

Tests mirror these paths, with system tests in `test/system/planning_mode_test.rb`,
`planning_milestones_test.rb` and `retirement_plans_test.rb`.

Locales are in `config/locales/views/planning/`, `views/retirement_plans/` and
`models/retirement_plan/`.

## Data model

| Table | Holds |
| --- | --- |
| `retirement_plans` | Plan settings, ordered `savings_targets` and account rates, allocation and withdrawal cuts in `growth_rates`, and the milestones its tax strategy follows in `strategy_anchors`. Each user has one `main` plan. A What If draft has `what_if_of_id`. |
| `retirement_plan_streams` | Income and spending lines with a nullable `flexible_percent` for recurring expenses |
| `retirement_plan_purchases` | Planned real assets with core price, date and financing columns, the milestones they are bought, sold and last replaced with, plus optional JSONB assumptions |
| `retirement_plan_contributions` | What goes from an income into a retirement account. No account means the plan's first one. |
| `retirement_plan_milestones`, `retirement_plan_milestone_criteria` | Milestones and the conditions that make them happen. `copied_from_id` is the milestone one in a copied plan was made from. |
| `retirement_plan_accounts` | The accounts chosen to fund it. No rows means every eligible one. |
| `retirement_plan_account_settings` | An account's growth, fee, dividends, access, owner and cost basis (`paid_in`). No row means its type's rate, no fee and the usual access rules of its kind. |

Plans belong to a user, not a family, because they are built from the accounts
that user counts in their finances. Balances and the user's date of birth are
shared by all their plans.

## Rules to keep

- **Calculations are pure.** `Simulation`, `AccountPool`, `Taxes`, `MonteCarlo`
  and the classes around them are handed every input, the reference date among
  them. Only `RetirementPlan` and its concerns read the database.
- **One reference date a page.** Take `Date.current` once in the controller and
  pass it as `as_of`. Reuse the same outlook for the same plan and date. It
  shares account roles and net worth within a balance sheet. A preview with a
  changed account builds its own path.
- **Opening a page writes no plan.** `RetirementPlan.for` returns an unsaved one.
- **A preview writes nothing.** The panel sends only the fields that changed to
  `retirement_plan/preview`, and keeps them in the browser until they are saved.
  Only the full planner needs the stream summary templates. Growth, Taxes and
  Chance still receive estimates. While dragging, the panel updates the list
  of changes only when a field joins or leaves that list.
  Each stream keeps its submitted fields and milestone choices in the form.
  Opening a date menu copies the unnamed month and age controls from the
  planner's template without a request.
- **Amounts carry a date.** A stream's amount is in the money of its
  `valued_on`. Rows are in the money of their year; `end_value_real` is in
  today's.
- **A missing exchange rate is reported.** The stream or account is left out,
  counted in `Outlook#unconverted`, and the page says so.
- **Two sources of savings.** With `own_income`, as every plan from the setup
  has, savings are the plan's own income less its own spending. Without it, they
  come from the last 12 whole months of transactions.
- **An account's own growth rate wins.** Next comes the optional investment glide path, then its type's
  (`TypeGrowth.type_of`), then the plan's `expected_annual_return`, which is also
  the brokerage rate. All are before inflation. Cash with a rate, its own or its
  type's, holds steady in simulated markets.
- **One record a year.** With accounts, a year's withdrawals, tax and balances
  come from its `AccountLedger::Record`. Don't work any of them out again from
  the yearly flows.
- **Accounts are pooled only when it matters.** While every account grows at the
  plan's rate, moves with the markets, has no fee and is open, and the plan has
  no brackets, the simulation uses one pot. Both routes must give the same total.
- **Three places move money by the month.** `Stretch#through`, `AccountPool::Walk`
  and the Float replays (`MonteCarlo#replay`, `AccountReplay`) follow the same
  order within a month. Change them together: with no volatility they must agree.
- **Salary is base pay.** A salary's bonus is a percentage of annualized base pay
  or an annual amount in the same currency. Both follow the salary's dates,
  growth and part-time share. Employee and employer rates apply to both by
  default. Turning that off scales both rates to the base-pay share before
  limits and taxes. Existing standalone bonuses remain independent.
- **A contribution says how it is funded.** `always` is taken off what the year
  has left before anything else, so a year that falls short draws on the other
  accounts for it. `income` puts in no more than the year saves. The employer's
  part always goes in. `Stretch::Part` has the first as `fixed` and the second as
  `workplace`.
- **A deposit has an account and a tax treatment.** `AccountPool#deposit_to`
  sends money that was taxed to the owner's Roth and the rest to their pre-tax
  account, whichever was named. Without such an account it goes to the named
  one. `AccountGrowth` adds an empty Roth when a Roth choice needs one.
- **Early access rules apply by default.** A setting's `access` is `usual`, which
  `AccountSuggestion#access` works out: 10% before 59½ for U.S. retirement
  accounts, 20% before 65 for an HSA, and none for a 457(b). It goes by the
  owner's month and year of birth.
- **A Roth has two layers.** What was paid in comes out first, free of tax and
  penalty. Its growth is income with a penalty until the account opens. The pool
  takes and returns what is left of the first as `paid_in`, beside the balances.
- **Required withdrawals pay for the year first.** A pre-tax U.S. retirement
  account gives up its share from 73 or 75, by its owner's age, for plans with
  brackets. `AccountPool` works it out from the balances, so simulated markets
  have their own. `withdrawal` is still what the year needed: the rest is the
  year's `reinvested`, which goes to the account the user chose for savings, or
  else the brokerage account that holds the most. Without one it goes to cash.
- **Interest and dividends are taxed each year.** All a cash account grows by is
  interest. A brokerage account pays `AccountSuggestion::DIVIDEND_RATE` unless
  its setting says otherwise. Both go by the balance as the year starts, and
  count as cost once taxed.
- **Tax goes by owner.** Partners who file apart are each taxed on what comes out
  of their own accounts (`Taxes::Drawn`), and half each of a shared one.
- **Withdrawals follow `AccountPool#draws_in`.** Money free of penalty comes
  first, by type in the plan's `withdrawal_order`: an empty one is
  `AccountPool::SOURCES`. Then come accounts with a penalty, the smallest first
  whatever the order. Locked ones are not drawn on until they open. A new type
  of money goes in `SOURCES` and in `AccountSuggestion#source`; saved orders
  take it last.
- **A strategy counts in whole years.** `AccountLedger` first takes out what the
  year needs, then converts what is left of the bracket as the year ends, and
  the conversion's tax goes back into what the year needs. A year already begun
  has none. Simulated markets carry the tax of the expected path, so they don't
  repeat the conversions themselves.
- **A strategy's years can follow milestones.** `strategy_anchors` names what an
  end follows, in place of its age, and `Simulation` gives it its years with
  `TaxStrategy#with_moments`. What starts with a milestone starts in the first
  whole year from it, as a move does, and what stops with it runs through the
  year before, so a milestone is never moved by what follows it. One behind
  already starts it now. One never reached never starts it, or never stops it.
  Deleting a milestone leaves the ages it gave.
- **A What If has its own milestones.** Its strategy follows its copies, so
  settings never go from a plan to its What If as they are: see
  `strategy_from_baseline` and `saved_strategy_settings`, which go by
  `copied_from_id`. The search for the best strategy tries ages only.
- **Account access and the retirement date follow nothing.** Access goes by the
  rules of an account and its owner's age. Milestones can follow retirement and
  money, which both need the retirement date first.
- **Health insurance settles with the year's tax.** Premiums are expenses. A
  line whose preset is `marketplace` or `medicare` has a `Stream#coverage`, and
  `HealthCosts` puts the subsidy and the surcharge for it in the year's `Bill`.
  `Bill#total` is only tax and `Bill#due` is what the year pays. A surcharge
  goes by the income of two years before, so `TaxedFlows` keeps each year's.
- **A strategy's insurance limits lower its bracket.** `AccountLedger` takes the
  smaller room of the two, in years where the limit matters: with marketplace
  insurance, or two years ahead of Medicare.
- **A strategy that aims for a Medicare cliff starts at 63.** Medicare looks at
  income from two years before, so `TaxStrategy#runs_in?` leaves earlier years
  as they are without a strategy, whichever of a couple is older.
- **The lowest-tax goal counts penalties.** `Optimizer` ranks it by
  `Try#taxes_and_penalties`. `Try#taxes` is still only tax.
- **A gains limit lowers it too.** `strategy_gains_limit` is the rate of the
  bracket gains stay in. `Taxes#gains_room` counts them on top of other income
  and stops at that bracket's end, in every year. Gains that have to be taken can still go over it.
- **Harvesting can have a gains limit of its own.** `harvests_gains_limit` counts
  only in `TaxStrategy#room` for gains, so conversions still fill the target.
  With both limits set, the lower one counts.
- **Harvesting changes cost, not balances.** `AccountLedger` takes gains as the
  year ends, up to what is left of the target after conversions, taxes them that
  year and adds them to the account's cost. Nothing is spent or moved.
- **The estate is "net legacy" on screen.** The attribute and the goal's key are
  still `estate`.
- **A part is judged against the strategy without it.** `StrategyModulesController`
  compares the plan with `without_strategy_module`, so conversions, shielding and
  harvesting each say what they add to the other two, and their changes don't sum
  to the strategy's.
- **No chosen accounts means all of them.** `conversions_account_ids` and
  `harvests_account_ids` are empty for every account, so one added later counts
  too. A choice of which none funds the plan any more is read the same way.
- **A strategy switched off keeps its settings.** With `strategy_on` false,
  `tax_strategy` is nil. Ask that, not the bracket, whether a plan follows one;
  `tax_strategy_set_up?` says whether there is one to switch on.
- **A move changes state and local tax from a January.** `Taxes` holds a
  `Residence` for each `move` milestone with a state, and `Simulation` settles
  them with `Taxes#with_moments`: each counts from the first whole year on or
  after it. Ask `Taxes#state_in` for a year's state, not the plan's `tax_state`,
  in anything worked out by the year.
- **Brackets need dollars.** `bracket_taxes?` is true only for a family whose
  currency is USD. Otherwise each income carries its own rate. An income with
  `own_tax_rate`, and any one-off, keeps its rate either way.
- **An early milestone stays put.** The timeline settles milestones one at a
  time, and what one starts changes only later months, but for the tax of its
  year.

## Advanced portfolio allocation

Growth and inflation has an opt-in editor. The `allocation` key inside
`growth_rates` stores percentage inputs and ages. Partial preview edits merge
with the saved settings. Turning the switch off restores ordinary rates.
Copies and What If drafts inherit this column. Account-specific growth wins.
Bank accounts, crypto and real assets are outside the mix.

`GlidePath` linearly interpolates stock and bond weights at the age the owner
turns each calendar year. Cash is the remainder. Annual rebalancing is implicit,
with no simulated sales or transaction costs. The mix stays constant outside
the first and last points. Growth includes dividends and interest once. For a
taxable investment following the path, these weighted yields replace its usual
dividend assumption and feed both income and basis in the ledger.

In `AccountReplay` the plan's market log shock scales with stock weight.
Bond and cash assumptions are deterministic. The model does not simulate
independent bond volatility or correlations. As elsewhere, simulated paths
replay the baseline tax amounts. The heatmap shifts the blended return.

## Flexible withdrawals

Chance of success stores the optional cut as a fraction in
`growth_rates["withdrawal_cut"]`. Missing or zero keeps the original withdrawals.
The first eligible cut is the year after retirement. A negative nominal return
in the preceding simulated year reduces recurring net withdrawals for one year.
Consecutive losses repeat the same percentage against the original schedule.
Account replay uses opening portfolio weights and returns after fees, excluding
deposits and withdrawals. A partial first year uses its actual modeled duration.

For each stretch, both engines use `Simulation#reduced_withdrawal` to cap
the requested reduction at the sum of active flexible costs. Expenses use their
converted, indexed amounts and actual duration. The stream’s `flexible_percent`
is 0 for essential, 1–99 for partially flexible and 100 for discretionary.
New expenses default to essential. A null on an older expense keeps it eligible
under the plan rule until classified. Repayments and scheduled purchase costs
never contribute to the cap. One-time payments, required distributions,
baseline tax bills and the deterministic outlook stay unchanged. The rule applies across simulated ranges, stress tests, the heatmap
and the confidence search. Historical market testing and recalculating taxes for each simulated market path are out of scope.

## Savings priorities

Flows stores ordered account IDs and nominal family-currency balance targets
in `savings_targets`. With no targets the original savings account rule applies.
Each new receipt fills shortfalls in order. Monthly savings do the same after
growth, fees and directed deposits. The rest goes to the chosen savings
account. A target never transfers an existing surplus or prevents withdrawals.
Workplace contributions and reinvested required distributions keep their own
destinations. Unavailable target accounts are skipped.

`AccountPool::Walk` records the amounts actually saved per account for the tax
ledger. With targets, `AccountReplay` keeps otherwise identical accounts separate
and processes months with surplus individually so every market path fills its
own gaps. Keep these two calculations in sync.

## Planned purchases

In Assets, **Add a current asset** uses the existing account creation policy
and creates an Everyday account. Optional original price and month establish
an opening valuation on its first day, with a separate reconciliation for today. The account owner
is the signed-in user. **Plan a purchase** creates a plan-owned purchase only.
Both use the searchable `AssetPreset` chooser. The original asset and debt
picker remains available. Copies and What If drafts have independent purchases.

Both open in `DialogPanelComponent`, in the `modal` frame. Forms in it submit
inside the frame, so a refused one keeps its place over the page, and
`frame_redirect_to` leaves the popup after saving. Planned purchases are listed
with the other assets and open in the same popup.

The purchase editor opens on a summary of nine settings for property and eight
for other assets. Open a row to edit it, then use the arrows beside the page
counter, or the arrow back to the summary. The name is edited in the header.
Financing suggests a loan of 80% of the price until a down payment is typed. New House presets start
with 3.9% appreciation, 1.45% tax, 0.43% insurance and 1% maintenance. These
are editable examples. The preset never changes a saved purchase.

A purchase, its sale and the last year of its replacements each have a date or
follow a milestone or retirement (`RetirementPlan::Anchored`), and move with it.
An age is a date. `Timeline.settle` gives a followed purchase its dates, through
`PurchaseSchedule::Pending`, as it does a line's, so a milestone that goes by
money sees what was bought with an earlier one. Ask
`RetirementPlan#purchase_schedules` with the simulation's `moments` for the dates:
without them, what waits for a milestone is left out.

- A milestone already behind buys or sells next month, the first the plan can
  still act in: nothing is owned until it is paid for. Assets warns of it.
- A purchase whose milestone is never reached, or switched off, isn't made, and a
  sale isn't either.
- A sale that a milestone moves to the purchase or before it doesn't happen.
  Assets warns of it, and choosing such dates is refused.
- Deleting a milestone leaves the dates it gave (`Purchase#let_go!`). One never
  reached can't be deleted while a purchase waits for it.

A sale's menu has **Never** among its choices. The slider under each date drags its year.
Typed amounts drive instant nominal estimates. The server validates
and calculates the saved projection. The `assumptions` object defaults to empty
for older purchases. Valuables and other presets use the existing home financing
columns but contribute to the other assets total, outside property and vehicles.

`PurchaseSchedule` charges price less loan plus fees at the start of the month.
Market value may differ from price. Growth respects optional bounds. Fixed-rate
loans amortize monthly with an optional payment override and smaller final payment.
Rental income can be enabled independently of property type. Older rentals without an explicit switch keep their original rental behavior. Costs and rent run through the month before sale. The anniversary value sets
maintenance, improvements and insurance. Tax uses the assessment and optional
annual growth cap. Improvements are costs only. Rent is ordinary income under
bracket taxes. The sale nets out remaining principal, percentage and fixed fees.
Replacement cycles repeat the holding period after an optional gap, scaling
amounts until the selected year or plan end.

Funding and receipts follow normal plan flows. There is no property-specific
capital gains exemption, forced sale, offset loan account or liquidity flag.
Remove a planned purchase once recorded in Everyday to avoid double counting.

## Simplifications

Know these before comparing a plan with another tool:

- Taxes leave out credits and itemized deductions. Of the states that take off
  federal tax, only Oregon's is counted.
- State brackets and deductions rise with inflation only where `indexed` in
  `us_income_tax.yml` says the state's law raises them. Rate cuts that wait on a
  state's revenue are left out until they are certain.
- A state's exclusion for retirement income is each partner's own, by whose
  account the money left, except where the state has one amount for a couple.
- The marketplace premium entered is taken as the one the subsidy goes by, the
  second-lowest-cost Silver plan's. There is no subsidy below the poverty
  level, or below 138% of it where the state expanded Medicaid. Medicaid isn't
  modeled, so those years pay the full premium.
- Medicare surcharges go by the plan's own first years where it has no income
  from two years before. Appeals after retiring aren't modeled.
- All dividends are taken to be qualified, and states tax them as they do gains.
- Required withdrawals use the Uniform Lifetime Table, and start by age even for
  someone still working. In the first year they are the part of the year left.
- Where neither the user nor a holding's cost basis says what was paid in, half
  of the balance is taken to be (`ASSUMED_PAID_IN`), for a Roth as well.
- The ledger tracks the five-year wait for converted amounts. A Roth 401(k) is
  treated as a Roth IRA, and the five years a Roth has to be open are left out.
- HSA withdrawals are all taxed as income, as a plan doesn't say which spending
  is medical.
- An employer adds a flat share of pay. A match that depends on what the user puts
  in isn't modeled.
- Contribution limits rise with the plan's inflation without rounding, and the
  income limits on IRAs are left out. What a limit keeps out stays in the pay. A
  partner has their own limits, and family HSA limits apply to a household with a partner or children.
- Contributions to an IRA or HSA are taken off income like those to a 401(k).
- Social Security is estimated as if today's pay were earned over a whole career.
- In net worth, existing property grows at its own rate, else the plan's property rate,
  or keeps pace with inflation without either, and vehicles lose 15% a year. Neither funds the plan.
- A home's costs (`RetirementPlan::Home`) are expenses with a `home_cost`. One
  with a `home_rate` is that share of the home's value and changes with it; one
  without is an amount that keeps up with inflation.
- Simulated markets replay the yearly flows and tax of the expected path, so tax
  does not change with the market.
- The year of a move is taxed all in one state: the old one, unless the move
  comes in January. Home costs, insurance prices and the plan's current income
  still go by the state it starts in.
- Tax is paid evenly over the year, without early or late instalments.
- One-off amounts without a month come as the year starts. What a year
  brings in pays for the rest of that year before any of it is saved.
- An account opens at the start of the month its owner reaches the age.

## Figures that go out of date

Review these every year. Each file names its sources.

| File | Figures | Now from |
| --- | --- | --- |
| `config/us_income_tax.yml` | Federal brackets, deductions and gains | 2027 |
| `config/us_income_tax.yml` | Estate tax exemption and rate | 2027 |
| `config/us_income_tax.yml` | State brackets, and rate changes already in law (`changes`) | 2026 |
| `config/us_state_retirement_tax.yml` | State rules for retirement income | 2026, some 2025 |
| `config/us_local_tax.yml` | City, county and school district taxes | December 2026 |
| `config/us_health_insurance.yml` | Medicare premiums and surcharges, poverty level, subsidy shares and marketplace prices by state | 2027 |
| `config/us_contribution_limits.yml` | Yearly limits on retirement accounts and HSAs | 2027 |
| `config/us_household_spending.yml` | Typical spending | 2025 |
| `config/us_home_costs.yml` | Property tax by state, home insurance and upkeep | 2024 by state, 2025 average |
| `required_withdrawals.rb` | Starting ages and the IRS table | Table from 2022 |
| `social_security.rb` | Benefit formula, pay limit and average benefit | 2027 |
| `setup/person.rb` | Typical pay and workplace contributions | 2026 |

The setup's starting growth and inflation rates (`Setup::STARTING_RATES`) are
choices, not published figures.

`taxes.rb` also holds amounts fixed in law, including a deduction for people of
65 and over that ends after 2028. Change `year` and `states_year` with the
tables: brackets grow with inflation from those years. Then drop the `changes`
that the new tables have in them.

## Common tasks

### Adding an input that changes the projection

1. Migration, with a database check that mirrors the validation.
2. Pass it through `RetirementPlan#simulation_inputs`. Keep the calculation pure.
3. Add it to the fingerprint in `MonteCarloCache.key`, or a change to it will
   show an old result. If the engine or the result's shape changes, raise
   `VERSION`.
4. Copies take every column of a plan except `Variants::OWN_ATTRIBUTES`. A new
   table needs adding to both `copy!` and `keep_what_if!`.
5. If the setup asks for it, add it to `RetirementPlan::Setup`, and to
   `Setup::CarriedOver` so a later plan starts from it.
6. To change it on the planner, add it to `RetirementPlan::Inputs` and to one of
   the panel's groups in `app/views/retirement_plans/inputs/`.
7. Test the calculation on its own, then the page.

### Adding something income or spending can be

Add it to `RetirementPlan::Preset::ALL`, with its name and hint under
`retirement_plans.presets`. A line saved without a preset goes by its type and
its name, so add a pattern to `NAMES` if people already have such lines. A new
group also needs a name in `planning.sections.groups` and a color in
`LinesSectionComponent::COLORS`: one that means nothing else on the page.

### Adding a planning page

1. Gate it with `require_preview_features!`.
2. Call `enter_planning_mode` before the page itself, not before frames or saves.
3. Use `RetirementPlanScoped`, and name the plan in forms and links with
   `plan_id`, so a page left open saves to the plan it shows.
4. Add it to `planning_step_items` if it is a step of the plan, or to
   `planning_nav_items` if it belongs in the menu beside them.
5. For a list beside a chart, include `PlanningSection` and render a
   `RetirementPlans::SectionComponent` inside `planning/sections/_page`.
   An item that can be changed opens on a page of its own that renders the same
   section with a `RetirementPlans::PanelComponent` in it, and a `preview` action
   that draws only its outlook. Income and expense links target the nested
   `plan-section-item` frame so opening a line reuses the chart. The first edit
   previews the chart as usual. See `RetirementPlans::StreamsController` and
   `Planning::AccountSettingsController`.

### Changing the simulated markets

Runs use 5,000 paths, or 2,000 when accounts are replayed one by one
(`MonteCarlo::ACCOUNT_PATHS`). The seed comes from the user, so two plans meet
the same markets. The result loads in its own lazy frame; keep it out of the
page's own render. The whole result is about thirty runs, so a page that shows
only the chance of success asks for `MonteCarloCache.success_rate`.

A calculation goes on after its page is closed, and slows every other request to
the same server process meanwhile. One that takes seconds needs a `Thread.pass`
in its inner loop, as in `MonteCarlo#run` and `AccountLedger#advance`, so that
other pages go first.
