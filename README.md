# Sure FinPlan

A personal fork of [Sure](https://github.com/we-promise/sure), the open source personal finance app, that adds financial planning features.

> [!NOTE]
> This is an unofficial, non-commercial fork, kept for personal use and shared with friends and family. It is developed on its own, with no plans to merge it back into Sure. It is **not affiliated with, or endorsed by,** the Sure project or Maybe Finance, Inc.

## What this fork adds

Planning mode uses your Everyday balances as a starting point. Each person can create named plans, compare two projections and explore changes in a What If draft.

- **Setup and milestones** — Model a household, income, spending and retirement. Tie changes to a date, an age or a financial target.
- **Assets** — Project accounts, property, vehicles and debts. Use **Add a current asset** to record something you own. Choose **Plan a purchase** to model property, rentals, vehicles or valuables, including financing, ownership costs, sales and replacements.
- **Flows** — Set ordered balance targets for cash and taxable accounts, choose where surplus savings go and set a withdrawal order.
- **Growth and inflation** — Use simple rates or an optional age-based mix of stocks, bonds and cash. Individual account overrides take precedence.
- **Expenses and Chance of success** — Mark recurring costs as essential, discretionary or partly flexible. Optionally reduce withdrawals after simulated losses. The plan protects essential spending and limits each cut to the flexible amount available.
- **Taxes and estate** — Explore U.S. taxes, Roth conversions, gain harvesting, required distributions, health insurance costs and projected inheritance.

See the [planning guide](docs/llm-guides/financial-planning.md#current-status) for scope and modeling limits. When upgrading an existing installation, apply the [planning migrations](docs/llm-guides/financial-planning.md#planning-upgrade-checks) before opening the planner.

To turn it on, enable preview features under **Settings → Preferences**, then use the **Everyday | Planning** switch at the top right.

Projections are estimates for exploring ideas, not financial or tax advice.

## Running it

> [!IMPORTANT]
> Sure's published Docker images and one-click installs don't include this fork's features. To get them, run the app from this repository.

### For development

You need the Ruby version in [`.ruby-version`](.ruby-version), PostgreSQL and Redis. Sure's wiki has setup guides for [Mac](https://github.com/we-promise/sure/wiki/Mac-Dev-Setup-Guide), [Linux](https://github.com/we-promise/sure/wiki/Linux-Dev-Setup-Guide) and [Windows](https://github.com/we-promise/sure/wiki/Windows-Dev-Setup-Guide).

```sh
git clone https://github.com/kreamedkhaks/sure-finplan.git
cd sure-finplan
cp .env.local.example .env.local
bin/setup
bin/dev

# Optionally, load demo data
rake demo_data:default
```

Then visit http://localhost:3000. With the demo data, sign in as `user@example.com` with the password `Password1!`.

### With Docker

Build an image from this repository:

```sh
docker build -t sure-finplan --build-arg BUILD_COMMIT_SHA="$(git rev-parse HEAD)" .
```

Then follow Sure's [Docker guide](docs/hosting/docker.md) with two differences: start from this repository's [`compose.example.yml`](compose.example.yml), and replace each `ghcr.io/we-promise/sure:${SURE_IMAGE_TAG:-stable}` in it with `sure-finplan`.

The other guides in [`docs/`](docs) come from Sure and mostly apply here too. Please don't report problems with this fork to the Sure project.

## Credits

- **[Maybe Finance](https://github.com/maybe-finance/maybe)** built the original app and released it as open source. That repository is now archived.
- **[Sure](https://github.com/we-promise/sure)** is the community fork that keeps the app going. Nearly everything here is the work of its [contributors](https://github.com/we-promise/sure/graphs/contributors), including the retirement planner this fork builds on.
- **Bundled fonts and libraries** are listed with their licenses in [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).

## License

Sure FinPlan is distributed under the [GNU Affero General Public License, version 3](LICENSE), the same license as Maybe and Sure. Copyright in the original code stays with its authors, and the changes made here are under the same license.

This is a modified version of Sure. It was forked in December 2026 at commit [`5b4de17`](https://github.com/we-promise/sure/commit/5b4de17) and has been changed since 29 December 2026. The [commit history](https://github.com/kreamedkhaks/sure-finplan/commits/main) records each change and its date.

If you pass on a copy, or let other people use a version you changed over a network, the license asks you to offer them that version's source code under the same terms. The app links to this repository from its sign-in page and account menu. If you run your own changes, point `Sure::SOURCE_URL` in [`config/initializers/version.rb`](config/initializers/version.rb) at your copy.

The software comes with no warranty. See the license for the full terms.

### Trademarks

"Maybe" is a trademark of Maybe Finance, Inc., and is used here only to say where the code came from. Other product names and logos belong to their owners.
