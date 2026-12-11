// Demo stand-in for the Python backend, used only for layout screenshots
// (desktop vs phone) and the debug APK's "demo" launch extra. Every name, number and picture below is invented
// placeholder data; nothing here talks to Roblox. Only packaged in debug APKs.
(() => {
  const palettes = [
    ["#7b2ff7", "#f107a3"], ["#3a1c71", "#d76d77"], ["#0f2027", "#2c5364"],
    ["#c31432", "#240b36"], ["#11998e", "#38ef7d"], ["#fc4a1a", "#f7b733"],
    ["#1d2b64", "#f8cdda"], ["#000428", "#004e92"], ["#8e0e00", "#1f1c18"],
    ["#4568dc", "#b06ab3"], ["#0b8793", "#360033"], ["#ff512f", "#dd2476"],
  ];
  const svg = (w, h, [a, b], label, round) =>
    "data:image/svg+xml;charset=utf-8," + encodeURIComponent(
      `<svg xmlns='http://www.w3.org/2000/svg' width='${w}' height='${h}' viewBox='0 0 ${w} ${h}'>` +
      `<defs><linearGradient id='g' x1='0' y1='0' x2='1' y2='1'><stop offset='0' stop-color='${a}'/><stop offset='1' stop-color='${b}'/></linearGradient></defs>` +
      `<rect width='100%' height='100%' fill='url(#g)'/>` +
      (round ? `<circle cx='${w/2}' cy='${h*0.42}' r='${w*0.2}' fill='rgba(255,255,255,.85)'/><rect x='${w*0.22}' y='${h*0.66}' width='${w*0.56}' height='${h*0.4}' rx='${w*0.12}' fill='rgba(255,255,255,.7)'/>`
             : `<text x='50%' y='55%' text-anchor='middle' font-family='Arial Black,Arial' font-weight='900' font-size='${h/6}' fill='white' opacity='.92'>${label}</text>`) +
      `</svg>`);
  const gameNames = ["Neon Karaoke", "Night Shift", "Hallway Horror", "Lost Signals", "Sky Garden",
    "Elevator Club", "Fishing Pier", "Dino Valley", "Ball Arena", "Hangout Plaza", "Tower Run",
    "Pirate Cove", "Racing Rush", "Obby Peaks", "Cafe Story", "Space Base"];
  const game = (i) => {
    const name = gameNames[i % gameNames.length];
    const p = palettes[i % palettes.length];
    return {
      id: 1000 + i, placeId: 2000 + i, name, description: "Demo description for " + name + ".\nPlaceholder data used for layout screenshots.",
      creator: { id: 1, name: "DemoStudio", type: "Group" },
      thumbnailUrl: [svg(768, 432, p, name.toUpperCase())], iconUrl: svg(512, 512, p, name[0]),
      price: 0, allowedGearGenres: [], allowedGearCategories: [], isGenreEnforced: false, copyingAllowed: false,
      playCount: [534, 9300, 199600, 110700, 349, 970, 489, 145, 3300, 5400][i % 10], visits: 1234567 + i * 999,
      maxPlayers: 20, created: "2023-04-01T00:00:00Z", updated: "2026-11-30T00:00:00Z",
      studioAccessToApisAllowed: false, createVipServersAllowed: true, universeAvatarType: "R15",
      genre: "All", isAllGenre: true, isFavoritedByUser: false, favoritedCount: 4200 + i,
      upvotes: 90 + (i % 8), downvotes: 10 - (i % 8),
      playability: { isPlayable: true, playabilityStatus: "Playable" },
    };
  };
  const friendNames = ["Pufferfish", "Hoshii", "Kio", "Saepp", "Zee", "KingPleasant", "Kodok", "Scorpion",
    "ChalDevii", "Lory", "Lyapunov", "Rzel", "Otipst", "Ditto", "Mochi"];
  const friend = (i) => ({
    id: 500 + i, name: friendNames[i].toLowerCase(), displayName: friendNames[i],
    presence: i < 12 ? { type: "in_game", place: 2000 + i, universe: 1000 + i, job: 1, lastLocation: gameNames[i % gameNames.length] }
                     : { type: i === 12 ? "online" : "offline", place: null, universe: null, job: null, lastLocation: null },
    image: svg(150, 150, palettes[(i + 3) % palettes.length], "", true), friendStatus: "Friends",
  });
  const games = (n, off = 0) => Array.from({ length: n }, (_, i) => game(i + off));
  const me = { id: 1, name: "demo_user", displayName: "demo", robux: 0, image: svg(150, 150, palettes[9], "", true) };
  const servers = Array.from({ length: 8 }, (_, i) => ({ id: "srv" + i, maxPlayers: 20, playing: 20 - i * 2,
    playerTokens: [], playerAvatars: [0, 1, 2].map((k) => svg(60, 60, palettes[(i + k) % 12], "", true)),
    fps: 60, ping: 40 + i * 30, nextCursor: "" }));
  const api = {
    auth: {
      get_last_account: async () => ({ id: 1, name: "demo_user", displayName: "demo" }),
      switch_account: async () => ({ id: 1, name: "demo_user", displayName: "demo" }),
      get_all_accounts: async () => [{ id: 1, name: "demo_user", displayName: "demo", image: me.image }],
      login: async () => null, delete_account: async () => null, get_authentication_ticket: async () => "",
    },
    user: {
      get_authed_user: async () => me,
      get_followers_count: async () => ({ followersCount: 12, followingCount: 34, friendCount: 15 }),
      get_user_info: async (id) => ({ ...me, friendStatus: "Self", presence: null }),
      get_user_groups: async () => [], get_user_badges: async () => [], get_user_social_links: async () => ({}),
      get_user_creations: async () => games(3), get_user_favorites: async () => games(6, 3),
      get_user_friends: async () => friendNames.map((_, i) => friend(i)), get_user_3d_avatar: async () => null,
      search_users: async () => [],
    },
    friends: { get_authed_friends: async () => friendNames.map((_, i) => friend(i)) },
    games: {
      get_authed_continue: async () => games(6),
      get_authed_favorites: async () => games(9, 4),
      get_authed_recommendations: async () => games(16, 2),
      get_authed_recommendations_page: async () => [],
      get_vote_status: async () => ({ canVote: true, userVote: null, reason: null }),
      get_servers: async () => servers, get_servers_next_page: async () => [],
      get_servers_private: async () => [], get_servers_private_next_page: async () => [],
      search_suggestions: async (q) => gameNames.filter((n) => n.toLowerCase().includes(q.toLowerCase())),
      search_universes: async () => ["", games(12)], search_universes_next_page: async () => ["", []],
      set_vote: async () => null, set_favorite: async () => null,
    },
    utility: { launch_roblox: async () => true, create_shortcut: async () => true },
  };
  window.pywebview = { api, platform: "demo" };
})();
