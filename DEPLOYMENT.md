# Aevum Testnet deployment

This guide describes how to deploy a new immutable Tributary instance to QDay Aevum Testnet (chain ID 44005), using the tUSD8 token at `0x456569838f1d43009A91ebA4263147Afd7233483`.

The repository also contains a frontend and auditor API. The currently hosted applications are:

- Frontend: https://tributary-src.vercel.app/
- Auditor API: https://tributary-auditor.vercel.app/

Deploying a new contract does not automatically update either hosted application. Their contract-address configuration must be updated to the new instance.

## Important deployment facts

- The deployed contract is immutable and has no auditor-rotation mechanism.
- The report window is fixed in the constructor. The current testnet instance uses 30 seconds. A different report window requires a new contract deployment.
- The constructor enforces minimum and maximum bounds for report, funding, idle and challenge windows.
- The current testnet instance uses demo-compressed settings, not production recommendations.
- The auditor service must sign with the private key corresponding to the new contract's configured auditor address. Keep that key in the hosting provider's secret environment only.

## 1. Prepare a dedicated testnet deployer

Use a dedicated testnet-only wallet with enough tQDAY for deployment gas. Do not reuse the throwaway `SPIKE_PRIVATE_KEY` from the chain probe.

Import the wallet into a local encrypted Foundry keystore:

```bash
cast wallet import tributary-deployer --interactive
```

Set these non-secret values in your local, gitignored `.env`:

```dotenv
DEPLOYER_ADDRESS=0xYourDeployerPublicAddress
DEPLOYER_KEYSTORE=tributary-deployer
```

Keep the actual key only in the Foundry keystore. Never paste it into chat or commit it. The address supplied in `DEPLOYER_ADDRESS` must match the imported keystore account.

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

Expected chain ID is `44005`; tUSD8 decimals must be `6`. The deployer needs tQDAY for gas. The deployment script also checks the chain ID, token bytecode and token decimals before broadcast.

## 3. Simulate first (no live transaction)

```bash
forge script script/Deploy.s.sol:DeployScript \
  --rpc-url "$RPC_URL" \
  --account "$DEPLOYER_KEYSTORE" \
  --sender "$DEPLOYER_ADDRESS" \
  -vvv
```

Read the simulation output. Confirm the expected tUSD8 address, deployer address, auditor address and constructor parameters. A simulation does not deploy anything.

## 4. Broadcast the deployment

Only after the simulation output has been checked:

```bash
forge script script/Deploy.s.sol:DeployScript \
  --rpc-url "$RPC_URL" \
  --account "$DEPLOYER_KEYSTORE" \
  --sender "$DEPLOYER_ADDRESS" \
  --broadcast -vvv
```

Foundry will ask for the keystore password. The RPC receives a signed deployment transaction; the private key stays in the local keystore. Save the resulting contract address, transaction hash and deployment block number.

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

The code response must not be `0x`; token must match the tUSD8 address above. Confirm that the auditor is the intended dedicated auditor address and that the report/challenge windows match the chosen configuration.

## 6. Update the hosted applications

After a new contract is deployed and verified:

1. Set `VITE_TRIBUTARY_ADDRESS` and `VITE_DEPLOYMENT_BLOCK` in the frontend hosting environment.
2. Set `TRIBUTARY_ADDRESS` and `RPC_URL` in the auditor service environment.
3. Set `AUDITOR_SIGNING_KEY` as a hosting secret for the key that matches the new contract's immutable auditor address.
4. Confirm the auditor health endpoint reports the expected chain and `signerMatches: true`.
5. Redeploy the frontend and auditor service, then test the report flow with a test campaign before using the instance.

Do not use the current test deployment for meaningful funds. Its auditor and creator/deployer addresses are the same, and its hosted auditor key can exercise creator permissions.
