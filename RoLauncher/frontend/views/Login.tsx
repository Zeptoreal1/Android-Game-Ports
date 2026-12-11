import Button from "@/components/Button";
import NavStore from "@/stores/NavStore";
import UserStore from "@/stores/UserStore";
import { createSignal, onMount, Show } from "solid-js";

export default function Login() {
  const [_, setUser] = UserStore.user;
  const [isLoginLoading, setIsLoginLoading] = UserStore.isLoginLoading;
  const [__, setIsDataAvailable] = UserStore.isDataAvailable;
  const [loadingInfo, setLoadingInfo] = UserStore.loadingInfo;
  const isAndroid = () => (globalThis as any).pywebview?.platform === "android";
  const [clientInfo, setClientInfo] = createSignal("");

  onMount(async () => {
    while (typeof pywebview === "undefined") await new Promise((r) => setTimeout(r, 100));
    if (!isAndroid()) return;
    try {
      const info = await pywebview.api.utility.get_client_info();
      setClientInfo(
        info.installed
          ? `Roblox app ${info.versionName} found. Games open in it.`
          : "Roblox app not found. Install it from Google Play to play games."
      );
    } catch (error) {
      console.error(error);
    }
  });

  const handleLogin = async (startPage: "login" | "signup" = "login") => {
    setLoadingInfo(startPage === "signup" ? "Waiting for sign-up on roblox.com..." : "Waiting for login on roblox.com...");
    try {
      const authedUser = await pywebview.api.auth.login(startPage);
      if (authedUser) {
        setIsLoginLoading(true);
        setLoadingInfo("Signed in. Loading your account...");
        const userInfo = await pywebview.api.user.get_authed_user();
        setUser({
          id: userInfo.id,
          username: userInfo.name,
          displayName: userInfo.displayName,
          imageUrl: userInfo.image,
          robux: userInfo.robux,
        });
        UserStore.resetStore();
        // Start fresh with the new account, as switching accounts does; the
        // home screen only loads its data on start.
        window.location.reload();
      }
    } catch (error) {
      console.error("Login failed", error);
      setIsLoginLoading(false);
      setIsDataAvailable(false);
      setLoadingInfo(NavStore.errorText(error));
    }
  };
  return (
    <div class="w-screen h-screen fixed inset-0 flex flex-col items-center justify-center">
      {/* <img src="loginBg.jpg" alt="Background" class="fixed w-screen h-screen blur-2xl opacity-30" /> */}
      <img src="logoWhite.png" alt="Logo" class="w-60 mb-8 z-10 fixed" />
      <span class="h-80" />
      <Show when={!isLoginLoading()}>
        <Button
          class="relative overflow-hidden outline-white/50 bg-white/10 drop-shadow-[0_0_20px] text-lg px-8 py-2 font-semibold z-10 hover:scale-110 animate-pulse"
          onClick={() => handleLogin("login")}>
          Login
        </Button>
        <Button
          class="relative bg-white/5 text-sm px-6 py-1.5 mt-3 z-10 opacity-80"
          onClick={() => handleLogin("signup")}>
          Create account
        </Button>
      </Show>

      <Show when={isLoginLoading()}>
        <img src="loadingIcon.png" alt="Loading Icon" class="size-12 animate-spin opacity-30" />
      </Show>
      <p class="text-[10px] opacity-50 mt-4 min-h-5 max-w-80 text-center">{loadingInfo()}</p>
      <Show when={clientInfo()}>
        <p class="text-[10px] opacity-40 mt-1 max-w-80 text-center">{clientInfo()}</p>
      </Show>

      <p class="absolute bottom-8 opacity-50 text-xs text-center">
        You need roblox account to use this launcher.
        <br /> If you don't have one, you can create it on the official{" "}
        <a class="underline" href="https://www.roblox.com/CreateAccount" target="_blank">
          Roblox website
        </a>{" "}
        or on the login pop-up.
      </p>
    </div>
  );
}
