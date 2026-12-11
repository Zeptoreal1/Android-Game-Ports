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

export default {
  getTab,
  goTo,
  back,
  backgroundImage,
  gameTabData,
  userTabData,
  isSwitchingAccount,
  isLaunchingRoblox,
};
