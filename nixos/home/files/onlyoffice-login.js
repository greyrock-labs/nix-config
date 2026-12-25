// Added to OnlyOffice's start page (nixos/home/apps.nix): opens the Nextcloud login at the start of the program when
// this user is not signed in there. Closing the login tab leaves it closed until the next start.
(() => {
  const portal = "https://files.greyrock.io";
  let tries = 0;
  const timer = setInterval(() => {
    // The page creates PortalsStore with the saved connections already in it.
    if (!window.PortalsStore) return;
    const saved = window.PortalsStore.portals().filter((p) => p.provider === "nextcloud");
    if (saved.some((p) => p.logged)) return clearInterval(timer);
    // `logged` is undefined until the program has checked a saved connection. Without an answer, do nothing.
    if (saved.some((p) => p.logged === undefined)) {
      if (++tries > 15) clearInterval(timer);
      return;
    }
    clearInterval(timer);
    const login = { type: "outer", provider: "nextcloud", portal, entrypage: "/" };
    window.AscDesktopEditor.execCommand("auth:outer", JSON.stringify(login));
  }, 2000);
})();
