"use client";
import { useEffect, useState } from "react";
import { getSupabase } from "@/lib/supabase";

type Stats = Record<"capital"|"trust"|"integrity"|"wisdom"|"impact",number>;
interface Group {
  event_code: string; kind: "blessing"|"crisis"|"achievement"; tier: string;
  title: string; narrative: string; reference: string; nominal_delta: Stats;
  loss_reduction_pct: number; loss_cap: number|null;
  players: {player_id:string;nickname:string}[];
}
interface Payload {
  ok?: boolean; error?: string; batch_status?: "pending"|"applied"; round_no?:number;
  groups: Group[]; personal?: {stats_before:Stats;stats_after:Stats}|null;
}
const labels: Record<Group["kind"],string> = {blessing:"Blessing Events",crisis:"Crisis Events",achievement:"Kingdom Achievement"};
const signed=(v:number)=>v>0? "+"+v:String(v);
export default function EventRevelation({role,token,sessionId,roundNo,playerId,roundCount,onApplied}:{
  role:"moderator"|"player";token:string|null;sessionId:string;roundNo:number;playerId?:string;roundCount:number;onApplied?:()=>void;
}) {
  const [data,setData]=useState<Payload|null>(null);
  const [error,setError]=useState("");
  const [busy,setBusy]=useState(false);
  const moderator=role==="moderator";
  useEffect(()=>{
    if(!token)return;
    let cancelled=false, inFlight=false;
    async function load(){
      if(inFlight)return;
      inFlight=true;
      try{
        const supabase=getSupabase();
        const {data:d,error:e}=await supabase.rpc(moderator?"mod_get_round_events":"get_player_round_events",moderator?{p_token:token,p_session_id:sessionId,p_round_no:roundNo}:{p_token:token});
        if(cancelled)return;
        const p=d as Payload|null;
        if(e||!p||p.error){setError(p?.error??e?.message??"Gagal memuat event");return;}
        if(p.round_no!==roundNo)return;
        setData(p);setError("");
      }catch{if(!cancelled)setError("Gagal menghubungi server.");}
      finally{inFlight=false;}
    }
    void load();const timer=setInterval(()=>void load(),1500);
    return()=>{cancelled=true;clearInterval(timer);};
  },[token,sessionId,roundNo,moderator]);
  useEffect(()=>{if(data?.batch_status==="applied")onApplied?.();},[data?.batch_status,onApplied]);
  async function apply(){
    if(!moderator||!token||busy||data?.batch_status!=="pending")return;
    setBusy(true);setError("");
    try{
      const {data:d,error:e}=await getSupabase().rpc("mod_apply_round_events",{p_token:token,p_session_id:sessionId,p_round_no:roundNo});
      if(e||!d?.ok){setError(d?.error??e?.message??"Gagal menerapkan event");return;}
      const {data:next,error:readError}=await getSupabase().rpc("mod_get_round_events",{p_token:token,p_session_id:sessionId,p_round_no:roundNo});
      if(readError||!next?.ok){setError("Event telah diterapkan; memuat status ulang.");return;}
      setData(next as Payload);
    }catch{setError("Koneksi terputus. Periksa status sebelum mencoba ulang.");}
    finally{setBusy(false);}
  }
  return <section className="mt-4 rounded-2xl border border-slate-200 bg-white p-5 shadow-sm">
    <h2 className="text-lg font-bold text-slate-900">Event Revelation</h2>
    <p className="text-xs text-slate-500">Ronde {roundNo} · {data?.batch_status==="applied"?"Event telah diterapkan":"Menunggu pengumuman moderator"}</p>
    {error&&<p role="alert" className="mt-2 text-sm text-red-700">{error}</p>}
    {!data&&<p className="mt-3 text-sm text-slate-500">Memuat event…</p>}
    {(["blessing","crisis","achievement"] as const).map(kind=>{
      const groups=data?.groups.filter(g=>g.kind===kind)??[];
      if(!groups.length)return null;
      return <div key={kind} className="mt-4 space-y-2">
        <h3 className={kind==="crisis"?"text-sm font-bold text-red-700":"text-sm font-bold text-emerald-700"}>{labels[kind]}</h3>
        {groups.map(g=><article key={g.event_code} className={kind==="crisis"?"rounded-lg bg-red-50 p-3":"rounded-lg bg-emerald-50 p-3"}>
          <h4 className="font-semibold text-slate-900">{g.title}</h4>
          <p className="text-sm font-medium text-slate-700">{g.players.map(p=>p.nickname+(p.player_id===playerId?" (kamu)":"")).join(", ")}</p>
          <p className="mt-1 text-sm text-slate-700">{g.narrative}</p>
          <p className="mt-1 text-sm font-semibold text-slate-900">{Object.entries(g.nominal_delta).filter(([,v])=>Number(v)!==0).map(([k,v])=>k+" "+signed(Number(v))).join(" · ")}</p>
          {g.loss_reduction_pct>0&&<p className="text-sm font-semibold">Proteksi {g.loss_reduction_pct}% untuk kerugian Capital dan Impact {roundNo<roundCount?"di ronde berikutnya":"— tidak ada ronde berikutnya"}.</p>}
          {g.loss_cap!==null&&<p className="text-sm font-semibold">Kingdom Legacy: batas kerugian {g.loss_cap} per indikator {roundNo<roundCount?"di ronde berikutnya":"— tidak ada ronde berikutnya"}.</p>}
          <p className="mt-1 text-xs text-slate-500">{g.reference} · Efek aktual mengikuti batas nilai.</p>
        </article>)}
      </div>;
    })}
    {data?.personal&&<div className="mt-4 rounded-lg bg-slate-100 p-3"><h3 className="text-sm font-bold">Perubahan aktualmu</h3>{Object.entries(data.personal.stats_after).map(([key,v])=>{const old=data.personal!.stats_before[key as keyof Stats];return <p key={key} className="text-sm">{key}: {old} → {v} ({signed(Number(v)-Number(old))})</p>;})}</div>}
    {moderator&&<button type="button" onClick={()=>void apply()} disabled={busy||data?.batch_status!=="pending"} className="mt-4 w-full rounded-lg bg-slate-900 p-3 text-sm font-bold text-white disabled:opacity-40">{busy?"Menerapkan…":data?.batch_status==="applied"?"Event diterapkan":"Apply All Events"}</button>}
  </section>;
}
