# Tributary

Crowdfunding in tUSD8 on the Aevum testnet where money is released on a **risk-tiered
schedule**. A deterministic on-chain baseline sets the risk tier from verifiable facts. An
AI risk assessment, signed by an auditor key, can only **escalate** that tier, never lower
it. Backers can exit at any time with their pro-rata share of what is still locked. The AI
never touches funds.

> **Status: specification phase. No contract code exists yet.** Nothing in this repository
> should be read as a working feature until it is listed under "Working" below.

## Working
Nothing yet.

## Unfinished
Everything. See [docs/ROADMAP.md](docs/ROADMAP.md).

## Lineage note
Tributary is a new product and a fresh codebase. Nothing is imported from TrustLayer or any
earlier repository. The development method (specification first, requirement IDs, threat-test
matrix, honest limitations) is borrowed from TrustLayer. See [NOTICE](NOTICE).

## AI-assistance note
Tributary's design, specification and code are written by an AI engineer (Claude, by Anthropic).
The human owner sets the goal, supplies accounts and testnet funds, runs the deployments and tests
on their own machine, and accepted the design by delegating all design decisions to the engineer
(recorded in [docs/DESIGN-DECISIONS.md](docs/DESIGN-DECISIONS.md)). The owner did not review every
line or every decision, and no independent security review has happened. Passing tests is not
treated as proof of security. Treat every claim here as the engineer's claim and check it against
the tests and the evidence files in `docs/evidence/`.

## Authors
Hamad-pk (owner and copyright holder). Engineering by an AI engineer, as described in the
AI-assistance note above.

## License
MIT. See [LICENSE](LICENSE).
