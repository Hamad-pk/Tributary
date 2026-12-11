import { createPublicClient, custom, http, defineChain, parseAbi, type Address } from "viem";

export const chain = defineChain({
  id: 44005, name: "Aevum Testnet", nativeCurrency: { name: "tQDAY", symbol: "tQDAY", decimals: 18 },
  rpcUrls: { default: { http: [import.meta.env.VITE_RPC_URL || "https://rpc-test.qday.info"] } },
  blockExplorers: { default: { name: "Aevum Explorer", url: import.meta.env.VITE_EXPLORER_URL || "https://explorer-test.qday.info" } },
  testnet: true,
});
export const address = (import.meta.env.VITE_TRIBUTARY_ADDRESS || "0x0000000000000000000000000000000000000000") as Address;
export const explorer = import.meta.env.VITE_EXPLORER_URL || "https://explorer-test.qday.info";
export const auditorApi = import.meta.env.VITE_AUDITOR_API_URL || "http://localhost:8787";
export const deploymentBlock = BigInt(import.meta.env.VITE_DEPLOYMENT_BLOCK || "5341566");
export const tokenAddress = "0x456569838f1d43009A91ebA4263147Afd7233483" as Address;
export const publicClient = createPublicClient({ chain, transport: http(import.meta.env.VITE_RPC_URL || "https://rpc-test.qday.info") });
export const abi = parseAbi([
  "function token() view returns (address)",
  "function auditor() view returns (address)",
  "function campaignCount() view returns (uint256)",
  "function owed(address account) view returns (uint256)",
  "function minGoal() view returns (uint256)",
  "function minContribution() view returns (uint256)",
  "function minDuration() view returns (uint64)",
  "function maxDuration() view returns (uint64)",
  "function reportWindow() view returns (uint64)",
  "function campaign(uint256) view returns ((address creator,uint8 state,uint8 baselineTier,uint8 tier,bool reportAccepted,uint64 createdAt,uint64 reportDeadline,uint64 duration,uint64 openedAt,uint64 deadline,uint256 goal,uint256 bond,bytes32 contentHash,uint256 flags,uint256 raised,uint256 locked,uint256 liveShares,uint32 backerCount,uint64 lastProgressAt,uint8 tranchesClaimed,bool releasePending,uint64 claimableAt,uint32 exitCount,uint256 bondHeld,uint256 liveSharesAtAbandon,bool bondSettled))",
  "function contributions(uint256,address) view returns (uint256)",
  "function exited(uint256,address) view returns (bool)",
  "function owed(address) view returns (uint256)",
  "function createCampaign(uint256 goal,uint64 duration,uint256 bond,bytes32 contentHash) returns (uint256 id)",
  "function submitReport(uint256 id,(uint256 campaignId,bytes32 contentHash,uint8 tier,uint256 flags,uint256 policyVersion,uint64 issuedAt,uint64 expiry) report,bytes signature)",
  "function openWithoutReport(uint256 id)",
  "function contribute(uint256 id,uint256 amount)",
  "function finalize(uint256 id)",
  "function exit(uint256 id)",
  "function withdraw(address to)",
  "function requestRelease(uint256 id)",
  "function claimTranche(uint256 id)",
  "function reclaimBond(uint256 id)",
  "function markAbandoned(uint256 id)",
  "function nextRelease(uint256 id) view returns (uint256)",
  "function schedule(uint8 tier) pure returns (uint16[])",
  "event CampaignCreated(uint256 indexed id,address indexed creator,uint256 goal,uint64 duration,uint256 bond,bytes32 contentHash,uint8 baselineTier,uint64 reportDeadline)",
  "event CampaignOpened(uint256 indexed id,uint8 tier,uint8 baselineTier,bool reportAccepted,uint8 reportTier,uint256 flags,uint64 fundingDeadline)",
  "event Contributed(uint256 indexed id,address indexed backer,uint256 amount,uint256 raised)",
  "event CampaignFinalized(uint256 indexed id,uint8 state,uint256 raised)",
  "event Exited(uint256 indexed id,address indexed backer,uint256 shares,uint256 payout)",
  "event Withdrawn(address indexed account,address indexed to,uint256 amount)",
]);
export const erc20Abi = parseAbi([
  "function approve(address spender,uint256 amount) returns (bool)",
  "function allowance(address owner,address spender) view returns (uint256)",
  "function balanceOf(address owner) view returns (uint256)",
  "function decimals() view returns (uint8)",
  "function receiveWithAuthorization(address from,address to,uint256 value,uint256 validAfter,uint256 validBefore,bytes32 nonce,uint8 v,bytes32 r,bytes32 s)",
]);
export function getWalletClient(provider: any) { return createPublicClient({ chain, transport: custom(provider) }); }
export const stateNames = ["Unknown","Pending report","Open","Failed","Active","Completed","Abandoned"];
export const tierNames = ["Low","Medium","High"];
