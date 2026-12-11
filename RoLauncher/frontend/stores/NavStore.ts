import { createSignal } from "solid-js";

type Tab = "Home" | "Avatar" | "Friends" | "Creator" | "User" | "Game" | "Search";

const [getCurrentTab, setCurrentTab] = createSignal("Home" as Tab);

const backgroundImage = createSignal<string>("test.jpg");

const getTab = getCurrentTab;
const tabHistory: Tab[] = [];
const goTo = (tab: Tab, fromBack = false) => {
  if (tab === getTab()) return;
  if (!fromBack) {
    tabHistory.push(getTab());
    if (tabHistory.length > 50) tabHistory.shift();
  }
  document.getElementById("content-wrapper")?.scrollTo({ top: 0 });
  setCurrentTab(tab);
};

// Android system Back: close an open dialog, else return to the previous tab.
// Returns false when there is nowhere to go back to.
const back = (): boolean => {
  const dialog = document.querySelector('[role="dialog"]');
  if (dialog) {
    dialog.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
    return true;
  }
  const prev = tabHistory.pop();
  if (prev && prev !== getTab()) {
    goTo(prev, true);
    return true;
  }
  if (getTab() !== "Home") {
    goTo("Home", true);
    return true;
  }
  return false;
};

const gameTabData = createSignal<{ ref: Tab; data: Game }>();
const userTabData = createSignal<{
  ref: Tab;
  userId: number | undefined;
  initialData?: {
    name: string;
    displayName: string;
    image: string;
    friendStatus?: "Friends" | "NotFriends" | "RequestSent" | "RequestReceived" | "Self";
    presence?: {
      type: string;
      place: number | null;
      universe: number | null;
      job: number | null;
      lastLocation: string | null;
    } | null;
  };
}>(); // undefined = authed user
const isSwitchingAccount = createSignal(false);
const isLaunchingRoblox = createSignal(false);
const launchStatus = createSignal("");

const errorText = (error: unknown) =>
  String((error as Error)?.message ?? error)
    .replace(/^[A-Za-z]+Error: /, "")
    .replace(/^LoginCancelled: .*/, "Login was cancelled.");

// Shows the "Launching Roblox..." overlay for a launch call, keeps it up long
// enough to read a failure, and always clears it (a rejected call used to leave
// the overlay up forever).
const runLaunch = (launch: Promise<boolean | unknown>) => {
  isLaunchingRoblox[1](true);
  launchStatus[1]("");
  const hold = (message: string, ms: number) =>
    new Promise((resolve) => {
      launchStatus[1](message);
      setTimeout(resolve, ms);
    });
  return launch
    .then((ok) => (ok === false ? hold("Roblox didn't start.", 2500) : undefined))
    .catch((error) => {
      console.error("Launch failed", error);
      return hold(errorText(error), 4000);
    })
    .finally(() => {
      isLaunchingRoblox[1](false);
      launchStatus[1]("");
    });
};

export default {
  getTab,
  goTo,
  back,
  backgroundImage,
  gameTabData,
  userTabData,
  isSwitchingAccount,
  isLaunchingRoblox,
  launchStatus,
  runLaunch,
  errorText,
};
