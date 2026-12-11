import { LockIcon } from "@/components/icons/LockIcon";
import { PlayIcon } from "@/components/icons/PlayIcon";
import LazyImage from "@/components/LazyImage";
import { For, Show } from "solid-js";

// One private server the signed-in account can join (Roblox only lists those).
export default function PrivateServerCard(props: {
  server: PrivateServer;
  index: number;
  onJoin: () => void;
}) {
  const s = () => props.server;
  const fill = () => (s().maxPlayers ? Math.min(100, (s().playing / s().maxPlayers) * 100) : 0);
  const full = () => s().maxPlayers > 0 && s().playing >= s().maxPlayers;
  const owner = () => s().owner?.displayName || s().owner?.name || "Unknown";

  return (
    <button
      onClick={() => props.onJoin()}
      disabled={full()}
      class="group relative overflow-hidden text-left rounded-2xl p-4 flex flex-col gap-3 bg-gradient-to-br from-white/12 to-white/5 hover:from-white/16 hover:to-white/8 ring-1 ring-white/10 hover:ring-white/20 transition-[scale,background-color,box-shadow] duration-300 ease-out cursor-pointer active:scale-95 disabled:cursor-not-allowed disabled:opacity-60 animate-[fadeIn_0.3s_ease-out_forwards] opacity-0 invisible"
      style={{ "animation-delay": `${props.index * 80}ms` }}>
      <LockIcon class="absolute -right-6 -bottom-6 size-28 opacity-[0.04] pointer-events-none" />

      {/* Name + status */}
      <div class="flex items-start gap-3 w-full">
        <div class="size-10 shrink-0 rounded-xl bg-white/10 flex items-center justify-center">
          <LockIcon class="size-5 opacity-70" />
        </div>
        <div class="min-w-0 flex-1">
          <p class="font-semibold text-sm truncate" title={s().name}>
            {s().name || "Private server"}
          </p>
          <p class="text-[11px] opacity-50 truncate">by {owner()}</p>
        </div>
        <span
          class={`shrink-0 text-[10px] font-semibold px-2 py-0.5 rounded-full ${
            full()
              ? "bg-red-500/20 text-red-300"
              : s().playing > 0
              ? "bg-green-500/20 text-green-300"
              : "bg-white/10 text-white/60"
          }`}>
          {full() ? "Full" : s().playing > 0 ? "Live" : "Empty"}
        </span>
      </div>

      {/* Players */}
      <div class="flex items-center gap-3 w-full">
        <div class="flex -space-x-3 min-h-8">
          <For each={s().playerAvatars?.slice(0, 5)}>
            {(avatar, i) => (
              <LazyImage
                src={avatar}
                style={{ "z-index": 10 - i() }}
                class="size-8 border-2 border-neutral-800 rounded-full bg-neutral-500"
              />
            )}
          </For>
          <Show when={s().playing > 5}>
            <span class="size-8 rounded-full bg-neutral-600 border-2 border-neutral-800 text-[10px] flex items-center justify-center z-10">
              +{s().playing - 5}
            </span>
          </Show>
          <Show when={s().playing === 0}>
            <span class="text-[11px] opacity-40 self-center">Nobody here yet</span>
          </Show>
        </div>
      </div>

      <div class="w-full flex flex-col gap-1">
        <div class="flex justify-between text-[11px]">
          <span class="opacity-50">Players</span>
          <span class="opacity-80 font-semibold">
            {s().playing}/{s().maxPlayers}
          </span>
        </div>
        <div class="h-1.5 w-full rounded-full bg-white/10 overflow-hidden">
          <div
            class={`h-full rounded-full transition-[width] duration-500 ${
              full() ? "bg-red-400" : fill() > 70 ? "bg-yellow-400" : "bg-green-400"
            }`}
            style={{ width: `${fill()}%` }}
          />
        </div>
      </div>

      <div
        class={`w-full flex items-center justify-center gap-2 rounded-full py-2 text-xs font-semibold transition-colors ${
          full() ? "bg-white/5" : "bg-white text-black group-hover:bg-white/90"
        }`}>
        <Show when={!full()}>
          <PlayIcon class="size-3.5" />
        </Show>
        {full() ? "Server full" : "Join"}
      </div>
    </button>
  );
}
