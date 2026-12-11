import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  createWalletClient, custom, encodeAbiParameters, formatUnits, keccak256,
  parseUnits, stringToHex, toHex, type Address, type Hash
} from "viem";
import {
  abi, address, auditorApi, chain, deploymentBlock, erc20Abi, explorer,
  publicClient, stateNames, tierNames, tokenAddress
} from "./contract";

declare global { interface Window { ethereum?: any } }

type Campaign = {
  id: bigint; creator: Address; state: number; baselineTier: number; tier: number;
  reportAccepted: boolean; reportDeadline: bigint; deadline: bigint; goal: bigint;
  bond: bigint; contentHash: `0x${string}`; flags: bigint; raised: bigint; locked: bigint;
  liveShares: bigint; backerCount: number; tranchesClaimed: number; releasePending: boolean;
  claimableAt: bigint; bondHeld: bigint; bondSettled: boolean;
};
type Content = { title: string; description: string; deliverables: string[]; evidenceLinks: string[] };
type Page = "campaigns" | "campaign" | "create" | "dashboard" | "report";
type TxState = { label: string; status: "pending" | "confirmed" | "failed"; hash?: Hash; message: string };

const blank: Content = { title: "", description: "", deliverables: [""], evidenceLinks: [""] };
const cleanText = (value: string, max: number) =>
  value.normalize("NFC").replace(/[\u0000-\u001f\u007f]/g, " ").replace(/\s+/g, " ").trim().slice(0, max);
const canonical = (c: Content) => JSON.stringify({
  description: cleanText(c.description, 4000),
  deliverables: c.deliverables.slice(0, 12).map(x => cleanText(x, 240)).filter(Boolean),
  evidenceLinks: c.evidenceLinks.slice(0, 8).map(x => cleanText(x, 500)).filter(Boolean),
  title: cleanText(c.title, 120)
});
const money = (v: bigint) => `${formatUnits(v, 6)} tUSD8`;
const short = (s: string) => `${s.slice(0, 6)}…${s.slice(-4)}`;
const flags = ["Prompt injection", "Unrealistic goal", "Vague deliverables", "No evidence", "Urgency pressure", "Empty/off-topic", "Suspected impersonation", "Prohibited content"];
const pageFromHash = (): Page => {
  const path = window.location.hash.replace(/^#\/?/, "");
  return (["campaigns", "campaign", "create", "dashboard", "report"].includes(path) ? path : "campaigns") as Page;
};
const friendlyError = (error: unknown) => {
  const raw = error instanceof Error ? error.message : String(error || "");
  const s = raw.toLowerCase();
  if (s.includes("user rejected") || s.includes("user denied") || s.includes("rejected the request")) return "You cancelled the wallet request. Nothing was submitted.";
  if (s.includes("insufficient funds")) return "Your wallet does not have enough tQDAY to pay the network fee.";
  if (s.includes("chain") && (s.includes("switch") || s.includes("network") || s.includes("4902"))) return "Switch MetaMask to Aevum Testnet (chain 44005), then try again.";
  if (s.includes("failed to fetch") || s.includes("network request")) return "Could not reach the network service. Check your connection and retry.";
  if (s.includes("insufficient allowance")) return "Token approval is missing. Approve tUSD8 before contributing.";
  if (s.includes("execution reverted") || s.includes("contract function")) return "The contract rejected this action. Check the campaign status, amount and wallet permissions.";
  return raw.length > 220 ? raw.slice(0, 217) + "…" : raw || "Something went wrong. Please try again.";
};

export default function App() {
  const [page, setPage] = useState<Page>(pageFromHash);
  const [account, setAccount] = useState<Address>();
  const [chainId, setChainId] = useState<number>();
  const [campaigns, setCampaigns] = useState<Campaign[]>([]);
  const [selected, setSelected] = useState<bigint>();
  const [detail, setDetail] = useState<Campaign>();
  const [content, setContent] = useState<Content>(blank);
  const [report, setReport] = useState<any>();
  const [releaseSchedule, setReleaseSchedule] = useState<number[]>([]);
  const [auditorMode, setAuditorMode] = useState("checking");
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [tx, setTx] = useState<TxState>();
  const [createStep, setCreateStep] = useState(1);
  const [goal, setGoal] = useState("0.5");
  const [bond, setBond] = useState("0.025");
  const [duration, setDuration] = useState("300");
  const [amount, setAmount] = useState("0.1");
  const [withdrawTo, setWithdrawTo] = useState("");
  const [owed, setOwed] = useState<bigint>();
  const [tokenBalance, setTokenBalance] = useState<bigint>();
  const [filter, setFilter] = useState("all");
  const scannedThrough = useRef<bigint>(deploymentBlock - 1n);
  const campaignsRef = useRef<Campaign[]>([]);
  const wallet = useMemo(
    () => window.ethereum && account ? createWalletClient({ account, chain, transport: custom(window.ethereum) }) : undefined,
    [account]
  );

  const navigate = (next: Page) => {
    window.history.pushState({}, "", next === "campaigns" ? "#/campaigns" : `#/${next}`);
    setPage(next);
    setError("");
  };

  useEffect(() => {
    const onPop = () => { setPage(pageFromHash()); setError(""); };
    window.addEventListener("popstate", onPop);
    return () => window.removeEventListener("popstate", onPop);
  }, []);

  useEffect(() => {
    if (!window.ethereum) return;
    const onAccounts = (accounts: string[]) => setAccount(accounts?.[0] as Address | undefined);
    const onChain = (id: string) => setChainId(Number(id));
    window.ethereum.on?.("accountsChanged", onAccounts);
    window.ethereum.on?.("chainChanged", onChain);
    window.ethereum.request({ method: "eth_accounts" }).then(onAccounts).catch(() => {});
    window.ethereum.request({ method: "eth_chainId" }).then((id: string) => setChainId(Number(id))).catch(() => {});
    return () => {
      window.ethereum.removeListener?.("accountsChanged", onAccounts);
      window.ethereum.removeListener?.("chainChanged", onChain);
    };
  }, []);

  const refresh = useCallback(async () => {
    if (address === "0x0000000000000000000000000000000000000000") {
      setLoading(false);
      return;
    }
    try {
      const latest = await publicClient.getBlockNumber();
      const foundIds = new Set<string>(campaignsRef.current.map(c => c.id.toString()));
      let from = scannedThrough.current + 1n;
      while (from <= latest) {
        const to = from + 999n > latest ? latest : from + 999n;
        const logs = await publicClient.getLogs({
          address,
          event: abi.find((x: any) => x.type === "event" && x.name === "CampaignCreated") as any,
          fromBlock: from,
          toBlock: to
        });
        for (const log of logs) foundIds.add(String((log as any).args.id));
        scannedThrough.current = to;
        from = to + 1n;
      }
      const ids = [...foundIds].map(BigInt);
      const rows = await Promise.all(ids.map(async id => {
        const c = await publicClient.readContract({ address, abi, functionName: "campaign", args: [id] }) as any;
        return { id, ...c } as Campaign;
      }));
      rows.sort((a, b) => a.id > b.id ? -1 : 1);
      campaignsRef.current = rows;
      setCampaigns(rows);
    } catch (e) {
      setError(friendlyError(e));
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void refresh();
    const timer = window.setInterval(() => void refresh(), 15000);
    return () => window.clearInterval(timer);
  }, [refresh]);

  useEffect(() => {
    let active = true;
    fetch(auditorApi + "/health")
      .then(r => { if (!r.ok) throw new Error("Auditor unavailable"); return r.json(); })
      .then(v => { if (active) setAuditorMode(v.mode || "mock"); })
      .catch(() => { if (active) setAuditorMode("offline"); });
    return () => { active = false; };
  }, []);

  useEffect(() => {
    if (selected === undefined) { setDetail(undefined); setReleaseSchedule([]); return; }
    const c = campaigns.find(x => x.id === selected);
    setDetail(c);
    if (!c) return;
    publicClient.readContract({ address, abi, functionName: "schedule", args: [c.tier] })
      .then((v: any) => setReleaseSchedule(v.map(Number))).catch(() => setReleaseSchedule([]));
  }, [selected, campaigns]);

  useEffect(() => {
    if (selected === undefined) { setReport(undefined); setContent(blank); return; }
    const local = localStorage.getItem("tributary:campaign-content:" + selected);
    const localContent = local ? JSON.parse(local) : null;
    const savedReportRaw = localStorage.getItem("tributary:campaign-report:" + selected);
    const savedReport = savedReportRaw ? JSON.parse(savedReportRaw) : null;
    fetch(auditorApi + "/api/campaigns/" + selected)
      .then(r => { if (!r.ok) throw new Error("No report found"); return r.json(); })
      .then(data => {
        const reportData = data.report ? data : (savedReport || data);
        const loadedContent = data.content || data.report?.content || savedReport?.content || localContent;
        setReport({ ...reportData, content: loadedContent });
        if (loadedContent) setContent(loadedContent);
      })
      .catch(() => {
        setReport(savedReport || { content: localContent });
        if (savedReport?.content || localContent) setContent(savedReport?.content || localContent);
      });
  }, [selected]);

  const run = async (label: string, fn: () => Promise<any>) => {
    setBusy(true); setError(""); setTx(undefined);
    try {
      const hash = await fn() as Hash;
      setTx({ label, status: "pending", hash, message: "Transaction submitted. Waiting for network confirmation…" });
      const receipt = await publicClient.waitForTransactionReceipt({ hash });
      if (receipt.status !== "success") throw new Error("Transaction reverted");
      setTx({ label, status: "confirmed", hash, message: `${label} confirmed on Aevum Testnet.` });
      await refresh();
      return true;
    } catch (e) {
      const message = friendlyError(e);
      setError(message);
      setTx({ label, status: "failed", message });
      return false;
    } finally {
      setBusy(false);
    }
  };

  const connect = async () => {
    setError("");
    if (!window.ethereum) { setError("Install MetaMask or another browser wallet to use Tributary."); return; }
    try {
      const [a] = await window.ethereum.request({ method: "eth_requestAccounts" });
      setAccount(a as Address);
      const current = Number(await window.ethereum.request({ method: "eth_chainId" }));
      setChainId(current);
      if (current !== chain.id) {
        try {
          await window.ethereum.request({ method: "wallet_switchEthereumChain", params: [{ chainId: toHex(chain.id) }] });
        } catch (switchError: any) {
          if (switchError?.code !== 4902) throw switchError;
          await window.ethereum.request({
            method: "wallet_addEthereumChain",
            params: [{
              chainId: toHex(chain.id), chainName: chain.name,
              nativeCurrency: chain.nativeCurrency,
              rpcUrls: chain.rpcUrls.default.http,
              blockExplorerUrls: [explorer]
            }]
          });
          await window.ethereum.request({ method: "wallet_switchEthereumChain", params: [{ chainId: toHex(chain.id) }] });
        }
        setChainId(chain.id);
      }
    } catch (e) { setError(friendlyError(e)); }
  };

  const ensureNetwork = async () => {
    if (!account) throw new Error("Connect your wallet first.");
    if (chainId !== chain.id) throw new Error("Switch MetaMask to Aevum Testnet (chain 44005) before submitting.");
    if (!wallet) throw new Error("Wallet is not ready. Reconnect it and try again.");
  };
  const write = async (functionName: string, args: any[] = []) => {
    await ensureNetwork();
    const { request } = await publicClient.simulateContract({ account: account!, address, abi, functionName, args } as any);
    return wallet!.writeContract(request);
  };
  const approve = async (value: bigint) => {
    await ensureNetwork();
    const { request } = await publicClient.simulateContract({
      account: account!, address: tokenAddress, abi: erc20Abi,
      functionName: "approve", args: [address, value]
    });
    return wallet!.writeContract(request);
  };

  const create = async () => {
    try {
      const c = {
        title: cleanText(content.title, 120),
        description: cleanText(content.description, 4000),
        deliverables: content.deliverables.slice(0, 12).map(x => cleanText(x, 240)).filter(Boolean),
        evidenceLinks: content.evidenceLinks.slice(0, 8).map(x => cleanText(x, 500)).filter(Boolean)
      };
      if (!c.title || !c.description || !c.deliverables.length) throw new Error("Add a title, project description and at least one deliverable.");
      const g = parseUnits(goal, 6), b = parseUnits(bond, 6), d = BigInt(duration);
      if (g <= 0n || b <= 0n || d < 60n) throw new Error("Enter a positive funding goal and bond, and a duration of at least 60 seconds.");
      const hash = keccak256(stringToHex(canonical(c)));
      if (!await run("Approve creator bond", () => approve(b))) return;
      if (!await run("Create campaign", () => write("createCampaign", [g, d, b, hash]))) return;
      const count = await publicClient.readContract({ address, abi, functionName: "campaignCount" }) as bigint;
      localStorage.setItem("tributary:campaign-content:" + count, JSON.stringify(c));
      setSelected(count); setContent(c); setCreateStep(1); navigate("campaign");
    } catch (e) { setError(friendlyError(e)); }
  };

  const submitReport = async () => {
    if (!detail) return;
    try {
      if (!content.title || !content.description) throw new Error("The original campaign description is not available in this browser.");
      const response = await fetch(auditorApi + "/api/reports", {
        method: "POST", headers: { "content-type": "application/json" },
        body: JSON.stringify({ campaignId: detail.id.toString(), content })
      });
      const data = await response.json();
      if (!response.ok) throw new Error(data.error || "The auditor could not generate a report.");
      const x = data.report;
      const submitted = await run("Submit signed risk report", () => write("submitReport", [
        detail.id,
        {
          campaignId: BigInt(x.campaignId), contentHash: x.contentHash, tier: x.tier,
          flags: BigInt(x.flags), policyVersion: BigInt(x.policyVersion),
          issuedAt: BigInt(x.issuedAt), expiry: BigInt(x.expiry)
        },
        data.signature
      ]));
      if (!submitted) return;
      // Vercel's serverless memory/file cache is not durable; retain the signed report
      // on the creating browser so the report viewer survives refreshes on this device.
      localStorage.setItem("tributary:campaign-report:" + detail.id, JSON.stringify(data));
      setReport(data);
    } catch (e) { setError(friendlyError(e)); }
  };

  const contribute = async (withAuthorization: boolean) => {
    if (!detail) return;
    try {
      await ensureNetwork();
      const value = parseUnits(amount, 6);
      if (value <= 0n) throw new Error("Enter a contribution greater than zero.");
      if (withAuthorization) {
        const salt = toHex(crypto.getRandomValues(new Uint8Array(32)));
        const nonce = keccak256(encodeAbiParameters([{ type: "uint256" }, { type: "bytes32" }], [detail.id, salt]));
        const validAfter = 0n;
        const validBefore = (await publicClient.getBlock()).timestamp + 600n;
        await run("Sign and contribute", async () => {
          const signature = await wallet!.signTypedData({
            account: account!,
            domain: { name: "tUSD8", version: "2", chainId: 44005, verifyingContract: tokenAddress },
            types: { ReceiveWithAuthorization: [
              { name: "from", type: "address" }, { name: "to", type: "address" },
              { name: "value", type: "uint256" }, { name: "validAfter", type: "uint256" },
              { name: "validBefore", type: "uint256" }, { name: "nonce", type: "bytes32" }
            ] },
            primaryType: "ReceiveWithAuthorization",
            message: { from: account!, to: address, value, validAfter, validBefore, nonce }
          });
          const auth = {
            from: account!, validAfter, validBefore, salt,
            v: parseInt(signature.slice(130, 132), 16),
            r: signature.slice(0, 66) as `0x${string}`,
            s: ("0x" + signature.slice(66, 130)) as `0x${string}`
          };
          return write("contributeWithAuthorization", [detail.id, value, auth]);
        });
      } else {
        if (!await run("Approve contribution", () => approve(value))) return;
        await run("Contribute", () => write("contribute", [detail.id, value]));
      }
    } catch (e) { setError(friendlyError(e)); }
  };

  const doAction = (label: string, functionName: string, args: any[] = []) =>
    void run(label, () => write(functionName, args));

  const loadWalletBalances = async () => {
    if (!account) return;
    try {
      const [o, b] = await Promise.all([
        publicClient.readContract({ address, abi, functionName: "owed", args: [account] }) as Promise<bigint>,
        publicClient.readContract({ address: tokenAddress, abi: erc20Abi, functionName: "balanceOf", args: [account] }) as Promise<bigint>
      ]);
      setOwed(o); setTokenBalance(b);
    } catch (e) { setError(friendlyError(e)); }
  };
  useEffect(() => { if (page === "dashboard" && account && chainId === chain.id) void loadWalletBalances(); }, [page, account, chainId]);

  const openCampaign = (id: bigint) => { setSelected(id); navigate("campaign"); };
  const visibleCampaigns = campaigns.filter(c => filter === "all" || (filter === "open" ? c.state === 2 : filter === "active" ? c.state === 4 : c.state === 1 || c.state === 3 || c.state === 5 || c.state === 6));
  const campaignHref = (id: bigint) => `${explorer}/address/${address}`;
  const auditorLabel = auditorMode === "live"
    ? "LIVE AUDITOR · REPORTS SIGNED BY CONFIGURED AUDITOR"
    : auditorMode === "mock"
      ? "MOCK AUDITOR · DETERMINISTIC DEMO MODE — NOT AN INDEPENDENT REVIEW"
      : auditorMode === "offline"
        ? "AUDITOR OFFLINE · ON-CHAIN HIGH-RISK FALLBACK AVAILABLE"
        : "CHECKING AUDITOR SERVICE";
  const campaignCount = campaigns.length;
  const activeCount = campaigns.filter(c => c.state === 4).length;
  const raisedTotal = campaigns.reduce((sum, c) => sum + c.raised, 0n);

  return <div className="app-shell">
    <header className="topbar">
      <button className="brand" onClick={() => navigate("campaigns")} aria-label="Tributary home">
        <span className="brand-mark">T</span><span className="brand-copy">tributary<small>FUNDING WITH ACCOUNTABILITY</small></span>
      </button>
      <nav className="main-nav" aria-label="Main navigation">
        <button className={page === "campaigns" || page === "campaign" ? "nav-active" : ""} onClick={() => navigate("campaigns")}>Campaigns</button>
        <button className={page === "create" ? "nav-active" : ""} onClick={() => { setCreateStep(1); navigate("create"); }}>Create</button>
        <button className={page === "dashboard" ? "nav-active" : ""} onClick={() => navigate("dashboard")}>Dashboard</button>
      </nav>
      <div className="wallet-area">
        <span className={chainId === chain.id ? "network-pill network-ok" : "network-pill"}>{chainId === chain.id ? "Aevum connected" : "Aevum · 44005"}</span>
        <button className="wallet-button" onClick={connect}>{account && chainId !== chain.id ? "Switch network" : account ? short(account) : "Connect wallet"}</button>
      </div>
    </header>

    <div className={auditorMode === "live" ? "auditor-banner live-banner" : auditorMode === "offline" ? "auditor-banner offline-banner" : "auditor-banner"}>
      <span className="banner-dot" />
      <span>{auditorLabel}</span>
      {auditorMode === "mock" && <span className="banner-explainer">Mock results are for demonstration only.</span>}
    </div>

    <main className="page-container">
      {(error || tx) && <section className={error || tx?.status === "failed" ? "feedback feedback-error" : "feedback"}>
        <div className="feedback-copy">
          <strong>{error ? "Action needs attention" : tx?.status === "pending" ? "Transaction pending" : tx?.status === "failed" ? "Transaction failed" : "Transaction confirmed"}</strong>
          <span>{error || tx?.message}</span>
        </div>
        {tx?.hash && <a href={`${explorer}/tx/${tx.hash}`} target="_blank" rel="noreferrer">View transaction ↗</a>}
        <button className="feedback-close" onClick={() => { setError(""); setTx(undefined); }} aria-label="Dismiss">×</button>
      </section>}

      {page === "campaigns" && <section className="page-view">
        <div className="page-intro intro-split">
          <div><span className="eyebrow">AEVUM TESTNET · tUSD8</span><h1>Funding, with <em>accountability.</em></h1>
            <p>Back projects with transparent risk assessments, staged releases and an on-chain exit path while funds remain locked.</p>
            <div className="intro-actions"><button className="button-primary" onClick={() => navigate("create")}>Launch a campaign <span>↗</span></button><a className="text-link" href={explorer} target="_blank" rel="noreferrer">Explore the network ↗</a></div>
          </div>
          <div className="intro-panel"><div className="intro-panel-top"><span>PROTOCOL SNAPSHOT</span><span className="live-indicator">● LIVE NETWORK</span></div>
            <div className="snapshot-number">{campaignCount.toString().padStart(2, "0")}<small>campaigns indexed</small></div>
            <div className="snapshot-bottom"><div><small>ACTIVE</small><strong>{activeCount}</strong></div><div><small>TOTAL RAISED</small><strong>{money(raisedTotal)}</strong></div><div><small>ASSET</small><strong>tUSD8</strong></div></div>
          </div>
        </div>
        <div className="section-heading"><div><span className="eyebrow">ON-CHAIN PROJECTS</span><h2>Explore campaigns</h2><p>Choose a project to inspect its funding, risk and release conditions.</p></div>
          <button className="button-secondary" onClick={() => void refresh()}>{loading ? "Loading…" : "↻ Refresh"}</button>
        </div>
        <div className="filter-row">
          {[["all", "All campaigns"], ["open", "Open for funding"], ["active", "Active"], ["other", "Other states"]].map(([v, label]) =>
            <button key={v} className={filter === v ? "filter-active" : ""} onClick={() => setFilter(v)}>{label}</button>)}
        </div>
        {loading && campaigns.length === 0 ? <div className="empty-state">Loading campaigns from Aevum Testnet…</div> :
          visibleCampaigns.length === 0 ? <div className="empty-state"><strong>No campaigns in this view.</strong><span>{campaigns.length === 0 ? "Be the first to publish a campaign on Tributary." : "Try another filter to see more campaigns."}</span><button className="button-primary" onClick={() => navigate("create")}>Create campaign</button></div> :
          <div className="campaign-grid">{visibleCampaigns.map(c => <button className="campaign-card" key={String(c.id)} onClick={() => openCampaign(c.id)}>
            <div className="campaign-card-top"><span className="campaign-id">CAMPAIGN / {String(c.id).padStart(4, "0")}</span><span className={`status-chip status-${c.state}`}>{stateNames[c.state] || "Unknown"}</span></div>
            <h3>Campaign #{c.id.toString()}</h3><p className="creator-line">Created by <strong>{short(c.creator)}</strong></p>
            <div className="risk-line"><span>Risk assessment</span><strong className={`risk-text risk-${c.tier}`}>{tierNames[c.tier]} risk</strong></div>
            <div className="funding-progress"><div><span>{money(c.raised)} raised</span><span>{money(c.goal)} goal</span></div><i><b style={{ width: `${Math.min(100, Number(c.raised * 100n / (c.goal || 1n)))}%` }} /></i></div>
            <div className="campaign-card-footer"><span>{c.backerCount} backers</span><span>View campaign <b>↗</b></span></div>
          </button>)}</div>}
        <div className="protocol-note"><strong>Funds do not move because of an AI score.</strong><span>Risk tiers influence the on-chain release schedule. Backers retain an exit option while funds remain locked.</span></div>
      </section>}

      {page === "campaign" && <section className="page-view">
        <button className="back-link" onClick={() => navigate("campaigns")}>← All campaigns</button>
        {!detail ? <div className="empty-state">Select a campaign from the campaign list to view its details.</div> : <>
          <div className="detail-heading"><div><span className="eyebrow">CAMPAIGN / {String(detail.id).padStart(4, "0")}</span><h1>Campaign #{detail.id.toString()}</h1><p>Created by <strong>{detail.creator}</strong></p></div><span className={`status-chip status-${detail.state}`}>{stateNames[detail.state]}</span></div>
          <div className="detail-layout">
            <div className="detail-main">
              <section className="surface-card"><div className="card-section-heading"><div><span className="eyebrow">PROJECT OVERVIEW</span><h2>{content.title || `Campaign #${detail.id}`}</h2></div><button className="text-link-button" onClick={() => navigate("report")}>View risk report ↗</button></div>
                <p className="body-copy">{content.description || "The campaign description is not stored on-chain. Open it on the browser where it was created or inspect the content hash and auditor report below."}</p>
                {content.deliverables?.filter(Boolean).length > 0 && <><h3 className="subheading">Planned deliverables</h3><ul className="deliverable-list">{content.deliverables.filter(Boolean).map((x, i) => <li key={i}><span>{String(i + 1).padStart(2, "0")}</span>{x}</li>)}</ul></>}
                {content.evidenceLinks?.filter(Boolean).length > 0 && <><h3 className="subheading">Supporting evidence</h3><div className="evidence-list">{content.evidenceLinks.filter(Boolean).map((x, i) => <a key={i} href={x} target="_blank" rel="noreferrer">{x} ↗</a>)}</div></>}
              </section>
              <section className="surface-card"><div className="card-section-heading"><div><span className="eyebrow">FUNDING PROGRESS</span><h2>{money(detail.raised)} <small>raised</small></h2></div><span className="goal-label">Goal {money(detail.goal)}</span></div>
                <div className="large-progress"><i><b style={{ width: `${Math.min(100, Number(detail.raised * 100n / (detail.goal || 1n)))}%` }} /></i></div>
                <div className="metric-row"><div><small>BACKERS</small><strong>{detail.backerCount}</strong></div><div><small>LOCKED</small><strong>{money(detail.locked)}</strong></div><div><small>CREATOR BOND</small><strong>{money(detail.bond)}</strong></div></div>
              </section>
              <section className="surface-card"><span className="eyebrow">RELEASE CONDITIONS</span><h2>Milestone schedule</h2><p className="muted-copy">The schedule is selected by the campaign's final on-chain risk tier.</p>
                <div className="tranche-list">{releaseSchedule.map((bps, i) => <div className="tranche-row" key={i}><span className="tranche-index">{String(i + 1).padStart(2, "0")}</span><div><strong>Tranche {i + 1}</strong><small>{i < detail.tranchesClaimed ? "Released" : detail.releasePending && i === detail.tranchesClaimed ? "Release requested" : i === detail.tranchesClaimed ? "Next tranche" : "Locked"}</small></div><b>{bps / 100}%</b></div>)}</div>
              </section>
            </div>
            <aside className="detail-side">
              <section className="risk-card"><span className="eyebrow">ON-CHAIN RISK CARD</span><div className={`risk-score risk-${detail.tier}`}>{tierNames[detail.tier]}<small>risk tier</small></div>
                <div className="risk-comparison"><div><small>BASELINE</small><strong>{tierNames[detail.baselineTier]}</strong></div><div><small>FINAL TIER</small><strong>{tierNames[detail.tier]}</strong></div></div>
                <p>{detail.reportAccepted ? "A signed auditor report was accepted by the contract." : "No signed auditor report has been accepted. The campaign may use the on-chain High-risk fallback."}</p>
                {detail.flags > 0n && <div className="flag-list">{flags.filter((_, i) => (detail.flags & (1n << BigInt(i))) !== 0n).map(f => <span key={f}>{f}</span>)}</div>}
                <button className="button-secondary full-width" onClick={() => navigate("report")}>Open full report ↗</button>
              </section>
              {detail.state === 2 && <section className="surface-card action-card"><span className="eyebrow">BACK THIS PROJECT</span><h3>Contribute tUSD8</h3><label className="field-label">Amount<input value={amount} onChange={e => setAmount(e.target.value)} inputMode="decimal" /></label><button className="button-primary full-width" disabled={busy || !account || chainId !== chain.id} onClick={() => void contribute(true)}>Sign & contribute</button><button className="button-secondary full-width" disabled={busy || !account || chainId !== chain.id} onClick={() => void contribute(false)}>Approve & contribute</button><small className="helper-copy">The signature method uses tUSD8 authorization. Approval is the fallback.</small></section>}
              <section className="surface-card action-card"><span className="eyebrow">CAMPAIGN ACTIONS</span>
                {detail.state === 1 && <><button className="button-primary full-width" disabled={busy || !account || chainId !== chain.id || auditorMode === "offline"} onClick={() => void submitReport()}>Generate & submit report</button><button className="button-secondary full-width" disabled={busy || !account || chainId !== chain.id} onClick={() => doAction("Open campaign as High risk", "openWithoutReport", [detail.id])}>Open without report · High risk</button></>}
                {detail.state === 2 && <button className="button-secondary full-width" disabled={busy || !account || chainId !== chain.id} onClick={() => doAction("Finalize funding", "finalize", [detail.id])}>Finalize funding</button>}
                {[2, 3, 4, 6].includes(detail.state) && <button className="button-secondary full-width" disabled={busy || !account || chainId !== chain.id} onClick={() => doAction("Exit campaign", "exit", [detail.id])}>Exit campaign</button>}
                {detail.state === 4 && !detail.releasePending && <button className="button-secondary full-width" disabled={busy || !account || chainId !== chain.id} onClick={() => doAction("Request tranche release", "requestRelease", [detail.id])}>Request tranche release</button>}
                {detail.state === 4 && detail.releasePending && <button className="button-primary full-width" disabled={busy || !account || chainId !== chain.id} onClick={() => doAction("Claim tranche", "claimTranche", [detail.id])}>Claim tranche</button>}
                {detail.state === 4 && <button className="button-secondary full-width" disabled={busy || !account || chainId !== chain.id} onClick={() => doAction("Mark campaign abandoned", "markAbandoned", [detail.id])}>Mark abandoned</button>}
                {[3, 5].includes(detail.state) || (detail.state === 4 && detail.liveShares === 0n) ? <button className="button-secondary full-width" disabled={busy || !account || chainId !== chain.id || detail.bondSettled} onClick={() => doAction("Reclaim creator bond", "reclaimBond", [detail.id])}>Reclaim creator bond</button> : null}
              </section>
            </aside>
          </div>
        </>}
      </section>}

      {page === "create" && <section className="page-view create-view">
        <div className="form-heading"><span className="eyebrow">PUBLISH ON AEVUM TESTNET</span><h1>Create a campaign</h1><p>Describe the work, set the funding terms, then review exactly what will be committed on-chain.</p></div>
        <div className="stepper">{["Project details", "Funding terms", "Review & publish"].map((label, i) => <div className={createStep === i + 1 ? "step active-step" : createStep > i + 1 ? "step complete-step" : "step"} key={label}><span>{createStep > i + 1 ? "✓" : i + 1}</span><small>{label}</small></div>)}</div>
        <div className="form-surface">
          {createStep === 1 && <><span className="eyebrow">STEP 01 / PROJECT</span><h2>What are you building?</h2><p className="muted-copy">Be specific. The submitted text is hashed and bound to the campaign's auditor report.</p>
            <label className="field-label">Campaign title<input maxLength={120} value={content.title} onChange={e => setContent({ ...content, title: e.target.value })} placeholder="e.g. Open-source payment rails for creators" /><small>{content.title.length}/120</small></label>
            <label className="field-label">Project description<textarea maxLength={4000} value={content.description} onChange={e => setContent({ ...content, description: e.target.value })} placeholder="Explain the problem, your solution, who benefits and how you will deliver it." /><small>{content.description.length}/4000</small></label>
            <div className="dynamic-fields"><div className="dynamic-heading"><label className="field-label">Deliverables</label><button className="text-link-button" onClick={() => setContent({ ...content, deliverables: [...content.deliverables, ""] })}>+ Add deliverable</button></div>
              {content.deliverables.map((v, i) => <div className="dynamic-input" key={i}><span>{String(i + 1).padStart(2, "0")}</span><input value={v} onChange={e => setContent({ ...content, deliverables: content.deliverables.map((x, j) => j === i ? e.target.value : x) })} placeholder="A measurable output or milestone" /><button onClick={() => setContent({ ...content, deliverables: content.deliverables.filter((_, j) => j !== i) })} aria-label="Remove deliverable">×</button></div>)}
            </div>
            <div className="dynamic-fields"><div className="dynamic-heading"><label className="field-label">Evidence links <em>optional</em></label><button className="text-link-button" onClick={() => setContent({ ...content, evidenceLinks: [...content.evidenceLinks, ""] })}>+ Add link</button></div>
              {content.evidenceLinks.map((v, i) => <div className="dynamic-input" key={i}><span>↗</span><input value={v} onChange={e => setContent({ ...content, evidenceLinks: content.evidenceLinks.map((x, j) => j === i ? e.target.value : x) })} placeholder="https://…" /><button onClick={() => setContent({ ...content, evidenceLinks: content.evidenceLinks.filter((_, j) => j !== i) })} aria-label="Remove evidence link">×</button></div>)}
            </div>
            <div className="form-actions"><span>Next: funding terms</span><button className="button-primary" onClick={() => { if (!content.title.trim() || !content.description.trim() || !content.deliverables.some(x => x.trim())) setError("Add a title, description and at least one deliverable."); else { setError(""); setCreateStep(2); } }}>Continue →</button></div>
          </>}
          {createStep === 2 && <><span className="eyebrow">STEP 02 / FUNDING</span><h2>Set your funding terms</h2><p className="muted-copy">All values are denominated in tUSD8. The creator bond is held by the contract under the campaign's bond rules.</p>
            <div className="two-fields"><label className="field-label">Funding goal<input value={goal} onChange={e => setGoal(e.target.value)} inputMode="decimal" /><small>Minimum goal: 0.5 tUSD8</small></label><label className="field-label">Creator bond<input value={bond} onChange={e => setBond(e.target.value)} inputMode="decimal" /><small>Bond is held on-chain</small></label></div>
            <label className="field-label">Funding duration<input value={duration} onChange={e => setDuration(e.target.value)} inputMode="numeric" /><small>Enter seconds. Minimum 60 seconds.</small></label>
            <div className="terms-summary"><div><span>Network</span><strong>Aevum Testnet · 44005</strong></div><div><span>Payment asset</span><strong>tUSD8 · 6 decimals</strong></div><div><span>Report window</span><strong>Defined by the deployed contract</strong></div></div>
            <div className="form-actions"><button className="button-secondary" onClick={() => setCreateStep(1)}>← Back</button><button className="button-primary" onClick={() => { try { if (parseUnits(goal, 6) < 500000n || parseUnits(bond, 6) <= 0n || BigInt(duration) < 60n) throw new Error("Goal must be at least 0.5 tUSD8, bond must be positive and duration at least 60 seconds."); setError(""); setCreateStep(3); } catch (e) { setError(friendlyError(e)); } }}>Review campaign →</button></div>
          </>}
          {createStep === 3 && <><span className="eyebrow">STEP 03 / CONFIRM</span><h2>Review before publishing</h2><p className="muted-copy">Check the information carefully. The content hash is permanent once the campaign is created.</p>
            <div className="review-block"><small>PROJECT</small><h3>{content.title}</h3><p>{content.description}</p><strong>Deliverables</strong><ul>{content.deliverables.filter(Boolean).map((v, i) => <li key={i}>{v}</li>)}</ul></div>
            <div className="review-grid"><div><small>FUNDING GOAL</small><strong>{goal} tUSD8</strong></div><div><small>CREATOR BOND</small><strong>{bond} tUSD8</strong></div><div><small>DURATION</small><strong>{duration} seconds</strong></div><div><small>NETWORK</small><strong>Aevum · 44005</strong></div></div>
            <div className="warning-note">Publishing requires two wallet transactions: approve the creator bond, then create the campaign. Do not close the page until both transactions are confirmed.</div>
            <div className="form-actions"><button className="button-secondary" onClick={() => setCreateStep(2)}>← Back</button><button className="button-primary" disabled={busy || !account || chainId !== chain.id} onClick={() => void create()}>{busy ? "Waiting for wallet…" : "Approve bond & publish"}</button></div>
          </>}
        </div>
      </section>}

      {page === "dashboard" && <section className="page-view">
        <div className="section-heading dashboard-heading"><div><span className="eyebrow">YOUR CONTROL ROOM</span><h1>Creator dashboard</h1><p>Track your campaigns, outstanding withdrawals and creator actions.</p></div><button className="button-primary" onClick={() => navigate("create")}>+ New campaign</button></div>
        {!account ? <div className="empty-state"><strong>Connect your wallet to continue.</strong><span>Your dashboard is scoped to the connected address.</span><button className="button-primary" onClick={connect}>Connect wallet</button></div> :
          chainId !== chain.id ? <div className="empty-state"><strong>Wrong network</strong><span>Switch your wallet to Aevum Testnet (chain 44005).</span><button className="button-primary" onClick={connect}>Switch network</button></div> :
          <>
            <div className="wallet-summary"><div><small>CONNECTED WALLET</small><strong>{short(account)}</strong><span>{account}</span></div><button className="button-secondary" onClick={() => void loadWalletBalances()}>↻ Refresh balances</button></div>
            <div className="dashboard-metrics"><div><small>tUSD8 BALANCE</small><strong>{tokenBalance === undefined ? "—" : money(tokenBalance)}</strong></div><div><small>WITHDRAWABLE</small><strong>{owed === undefined ? "—" : money(owed)}</strong></div><div><small>YOUR CAMPAIGNS</small><strong>{campaigns.filter(c => c.creator.toLowerCase() === account.toLowerCase()).length}</strong></div></div>
            <section className="surface-card withdraw-card"><div><span className="eyebrow">PULL PAYMENT</span><h2>Withdraw available funds</h2><p className="muted-copy">Tributary uses pull payments. Funds credited to your address must be withdrawn explicitly.</p></div><div className="withdraw-form"><label className="field-label">Recipient address<input value={withdrawTo || account} onChange={e => setWithdrawTo(e.target.value)} /></label><button className="button-primary" disabled={busy || !account} onClick={() => doAction("Withdraw available funds", "withdraw", [((withdrawTo || account) as Address)])}>Withdraw</button></div></section>
            <div className="section-heading compact-heading"><div><span className="eyebrow">CAMPAIGNS YOU CREATED</span><h2>Your campaigns</h2></div><span className="count-pill">{campaigns.filter(c => c.creator.toLowerCase() === account.toLowerCase()).length} total</span></div>
            <div className="dashboard-list">{campaigns.filter(c => c.creator.toLowerCase() === account.toLowerCase()).map(c => <button className="dashboard-campaign" key={String(c.id)} onClick={() => openCampaign(c.id)}><div><span className="campaign-id">CAMPAIGN / {String(c.id).padStart(4, "0")}</span><strong>Campaign #{c.id.toString()}</strong><small>{money(c.raised)} raised of {money(c.goal)}</small></div><div><span className={`status-chip status-${c.state}`}>{stateNames[c.state]}</span><b>Manage ↗</b></div></button>)}</div>
          </>}
      </section>}

      {page === "report" && <section className="page-view report-view">
        <button className="back-link" onClick={() => navigate("campaign")}>← Back to campaign</button>
        <div className="form-heading"><span className="eyebrow">RISK TRANSPARENCY</span><h1>Auditor report</h1><p>Inspect the campaign content, risk tier and signed report metadata. A report is not a guarantee of project success.</p></div>
        {!detail ? <div className="empty-state">Open a campaign first to view its report.</div> : <>
          <div className="report-header-card"><div><small>CAMPAIGN</small><strong>#{detail.id.toString()} · {content.title || "Untitled campaign"}</strong><span>Content hash: {detail.contentHash}</span></div><div className={`risk-score risk-${detail.tier}`}>{tierNames[detail.tier]}<small>on-chain tier</small></div></div>
          <div className="report-layout">
            <section className="surface-card"><span className="eyebrow">REPORT CONTENT</span><h2>Project information reviewed</h2>
              <h3 className="subheading">{content.title || "Campaign content unavailable"}</h3><p className="body-copy">{content.description || "The original project text is not available in this browser. The contract still stores its content hash."}</p>
              {content.deliverables?.length > 0 && <><h3 className="subheading">Deliverables</h3><ul className="deliverable-list">{content.deliverables.filter(Boolean).map((v, i) => <li key={i}><span>{String(i + 1).padStart(2, "0")}</span>{v}</li>)}</ul></>}
              {content.evidenceLinks?.filter(Boolean).length > 0 && <><h3 className="subheading">Evidence</h3><div className="evidence-list">{content.evidenceLinks.filter(Boolean).map((v, i) => <a key={i} href={v} target="_blank" rel="noreferrer">{v} ↗</a>)}</div></>}
            </section>
            <aside className="report-side">
              <section className="risk-card"><span className="eyebrow">ON-CHAIN RESULT</span><div className={`risk-score risk-${detail.tier}`}>{tierNames[detail.tier]}<small>risk tier</small></div><div className="risk-comparison"><div><small>BASELINE</small><strong>{tierNames[detail.baselineTier]}</strong></div><div><small>FINAL</small><strong>{tierNames[detail.tier]}</strong></div></div><p>{detail.reportAccepted ? "The contract accepted a signed auditor report." : "No signed report has been accepted on-chain."}</p>
                {detail.flags > 0n && <div className="flag-list">{flags.filter((_, i) => (detail.flags & (1n << BigInt(i))) !== 0n).map(f => <span key={f}>{f}</span>)}</div>}
              </section>
              <section className="surface-card metadata-card"><span className="eyebrow">REPORT VERIFICATION</span>
                <div className="metadata-row"><small>Auditor service</small><strong>{auditorMode === "live" ? "Live" : auditorMode === "mock" ? "Mock" : "Offline"}</strong></div>
                <div className="metadata-row"><small>Signature data</small><strong>{report?.signature ? "Returned by API" : "Not available in browser"}</strong></div>
                <div className="metadata-row"><small>On-chain acceptance</small><strong>{detail.reportAccepted ? "Accepted" : "Not accepted"}</strong></div>
                <div className="metadata-row"><small>Policy version</small><strong>{report?.report?.policyVersion ?? report?.policyVersion ?? "—"}</strong></div>
                <div className="metadata-row"><small>Report rationale</small><strong>{report?.report?.rationale ?? report?.rationale ?? "Not returned by service"}</strong></div>
                <a className="text-link" href={`${explorer}/address/${address}`} target="_blank" rel="noreferrer">Verify contract on explorer ↗</a>
              </section>
            </aside>
          </div>
        </>}
      </section>}
    </main>

    <footer className="site-footer"><div><strong>tributary</strong><span>Funding with accountability.</span></div><div><span>AEVUM TESTNET · CHAIN 44005 · tUSD8</span><a href={explorer} target="_blank" rel="noreferrer">Block explorer ↗</a></div><small>Risk assessments inform release rules. They do not guarantee outcomes.</small></footer>
  </div>;
}
