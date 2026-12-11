import NavStore from "@/stores/NavStore";

// Place IDs, universe IDs, roblox.com game / private-server / share links and
// roblox:// deep links typed into search or shared to the app.
export const looksLikeRobloxLink = (text: string) => {
  const t = text.trim();
  return /^\d{3,20}$/.test(t) || /roblox\.com\//i.test(t) || /^roblox:\/\//i.test(t);
};

export async function openRobloxLink(text: string): Promise<boolean> {
  NavStore.isLaunchingRoblox[1](true);
  NavStore.launchStatus[1]("Looking up link...");
  let result: Awaited<ReturnType<typeof pywebview.api.games.resolve_link>>;
  try {
    result = await pywebview.api.games.resolve_link(text);
  } catch (error) {
    await NavStore.runLaunch(Promise.reject(error));
    return true;
  }
  NavStore.isLaunchingRoblox[1](false);
  NavStore.launchStatus[1]("");

  const launch = result?.launch;
  if (launch && (launch.jobId || launch.linkCode || launch.accessCode)) {
    // A specific server or private-server invite: join it straight away.
    await NavStore.runLaunch(
      pywebview.api.utility.launch_roblox(
        "Play",
        undefined,
        launch.placeId,
        undefined,
        launch.jobId ?? undefined,
        launch.accessCode ?? undefined,
        launch.linkCode ?? undefined
      )
    );
    return true;
  }
  if (result?.game) {
    NavStore.gameTabData[1]({ ref: NavStore.getTab(), data: result.game });
    NavStore.backgroundImage[1](result.game.thumbnailUrl[0] ?? "");
    NavStore.goTo("Game");
    return true;
  }
  if (result?.shareUrl) {
    // Could not be resolved here (e.g. not signed in): Roblox's app checks it itself.
    await NavStore.runLaunch(pywebview.api.utility.open_share_link(result.shareUrl));
    return true;
  }
  if (result?.kind) {
    await NavStore.runLaunch(Promise.reject(new Error("No Roblox experience found for that ID or link.")));
    return true;
  }
  return false;
}
