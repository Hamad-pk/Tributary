# Aevum Testnet deployment

This deploys one immutable Tributary instance to QDay Aevum Testnet (chain ID 44005), using
the real tUSD8 token at `0x456569838f1d43009A91ebA4263147Afd7233483`.

## Important scope

This is a contract deployment only. The frontend, hosted auditor service and C7 auditor rotation
are not implemented. The deployed instance uses the deployer address as its auditor; it can still
open campaigns safely through `openWithoutReport` after the 30-second report window, at High risk.
Do not describe this as a live AI auditor.

The constructor parameters are demo-compressed but respect the contract's enforced floors:
30-second report/challenge windows, 60-second minimum campaign duration, 120-second idle limit,
0.5 tUSD8 minimum goal and 0.01 tUSD8 minimum contribution. The demo challenge windows are all
30 seconds. These are testnet demo settings, not production recommendations.

## 1. Prepare a dedicated testnet deployer

Use a dedicated testnet-only wallet with enough tQDAY for deployment gas. Do not reuse the
throwaway `SPIKE_PRIVATE_KEY` from the chain probe.

Import the wallet into a local encrypted Foundry keystore:

```bash
cast wallet import tributary-deployer --interactive
```

Set these non-secret values in your local, gitignored `.env`:

```dotenv
DEPLOYER_ADDRESS=0xYourDeployerPublicAddress
DEPLOYER_KEYSTORE=tributary-deployer
```

Keep the actual key only in the Foundry keystore. Never paste it into chat or commit it.
The address supplied in `DEPLOYER_ADDRESS` must match the imported keystore account.

## 2. Check the network and token

From WSL, in the repository root:

```bash
set -a
source .env
set +a

cast chain-id --rpc-url "$RPC_URL"
cast call "$TUSD8_ADDRESS" "decimals()(uint8)" --rpc-url "$RPC_URL"
cast balance "$DEPLOYER_ADDRESS" --rpc-url "$RPC_URL"
```

Expected chain ID is `44005`; tUSD8 decimals must be `6`. The deployer needs tQDAY for gas.
The deployment script also checks the chain ID, token bytecode and token decimals before broadcast.

## 3. Simulate first (no live transaction)

```bash
forge script script/Deploy.s.sol:DeployScript \
  --rpc-url "$RPC_URL" \
  --account "$DEPLOYER_KEYSTORE" \
  --sender "$DEPLOYER_ADDRESS" \
  -vvv
```

Read the simulation output. It must show the expected tUSD8 address and deployer/auditor address.
A simulation does not deploy anything.

## 4. Broadcast the deployment

Only after the simulation is correct:

```bash
forge script script/Deploy.s.sol:DeployScript \
  --rpc-url "$RPC_URL" \
  --account "$DEPLOYER_KEYSTORE" \
  --sender "$DEPLOYER_ADDRESS" \
  --broadcast -vvv
```

Foundry will ask for the keystore password. The RPC receives a signed deployment transaction;
the private key stays in the local keystore. Save the resulting contract address, transaction
hash and deployment block number.

## 5. Verify the deployment

Set the address printed by the script in your shell:

```bash
export TRIBUTARY_ADDRESS=0xYourDeployedTributaryAddress
cast code "$TRIBUTARY_ADDRESS" --rpc-url "$RPC_URL"
cast call "$TRIBUTARY_ADDRESS" "token()(address)" --rpc-url "$RPC_URL"
cast call "$TRIBUTARY_ADDRESS" "auditor()(address)" --rpc-url "$RPC_URL"
cast call "$TRIBUTARY_ADDRESS" "reportWindow()(uint64)" --rpc-url "$RPC_URL"
cast call "$TRIBUTARY_ADDRESS" "challengeHigh()(uint64)" --rpc-url "$RPC_URL"
```

The code response must not be `0x`; token must match the tUSD8 address above; auditor must
match the deployer; reportWindow and challengeHigh should both be `30`.

Record the deployed address, transaction hash, block number and source commit in the README
before submitting. Deployment alone is not the completed demo: the next step is to exercise the
create → wait for fallback → contribute → finalize → exit/withdraw flow with separate creator
and backer wallets on Aevum itself.
