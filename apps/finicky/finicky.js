const slackMessagePath =
  /^\/(?:archives\/([A-Z0-9]+)\/p(\d{7,})|messages\/([A-Z0-9]+)\/convo\/[A-Z0-9]+-(\d+\.\d{6}))\/?$/;

const firefox_profile = (profile, url) => ({
  name: `Firefox`,
  args: [
    "-n",
    "--args",
    "--profile",
    `/Users/adam/Library/Application Support/Firefox/Profiles/${profile}`,
    url.href,
  ],
});

const firefox_bitfreighter = (url) => firefox_profile("i9a1wojq.default", url);
const firefox_personal = (url) => firefox_profile("wLyTs3xr.Profile 1", url);

export default {
  // get bundle id: mdls /Applications/Firefox.app/ | grep kMDItemCF
  defaultBrowser: () => {
    const running = [
      "org.mozilla.firefoxdeveloperedition",
      "org.mozilla.firefox",
      "Safari",
      "org.chromium.Chromium",
    ].find((browser) => finicky.isAppRunning(browser));

    const powerInfo = finicky.getPowerInfo();
    const myDefault = powerInfo.isConnected ? "org.mozilla.firefox" : "Safari";

    return running == undefined ? myDefault : running;
  },
  options: {
    hideIcon: false,
    urlShorteners: ["applications.zoom.us", "bit.ly", "github.co", "t.co"],
  },
  rewrite: [
    {
      // strip tracking params
      match: ({ url }) => url.search.includes("utm_"),
      url({ url }) {
        const search = url.search
          .split("&")
          .filter((part) => !part.startsWith("utm_") || part == "t");
        return {
          ...url,
          search: search.join("&"),
        };
      },
    },
    {
      match: ({ url }) =>
        url.host === "bitfreighter.slack.com" &&
        slackMessagePath.test(url.pathname),
      url({ url }) {
        const [, archiveChannel, archiveTimestamp, channel, timestamp] =
          url.pathname.match(slackMessagePath);
        const message =
          timestamp ??
          `${archiveTimestamp.slice(0, -6)}.${archiveTimestamp.slice(-6)}`;
        return `slack://channel?team=T011H44Q50D&id=${channel ?? archiveChannel}&message=${message}`;
      },
    },
    {
      match: ({ url }) =>
        ["discord.com", "discordapp.com"].includes(url.host) &&
        url.pathname.startsWith("/channels/"),
      url: ({ url }) => ({ ...url, protocol: "discord" }),
    },
    {
      match: ({ url }) => url.host === "teams.microsoft.com",
      url({ url }) {
        // Build the URL string manually so we get the required single "/" between "msteams:" and "l/meetup-join…"
        return "msteams:" + decodeURI(url.pathname) + "?" + url.search;
      },
    },
  ],
  handlers: [
    {
      match:
        /^https:\/\/insiders.liveshare.vsengsaas.visualstudio.com\/join\?[A-Z0-9]$/,
      browser: "Visual Studio Code",
    },
    {
      match: ({ url }) => url.protocol === "slack",
      browser: "Slack",
    },
    {
      match: ({ url }) => url.protocol === "discord",
      browser: "Discord",
    },
    {
      match: /zoom.us\/j\//,
      browser: "us.zoom.xos",
    },
    {
      match: ({ url }) => url.protocol === "msteams",
      browser: "Microsoft Teams",
    },
    {
      match: /meet\.google\.com/,
      browser: "com.google.Chrome",
    },
    {
      match: (url, { opener }) =>
        url.hostname === "linear.app" && opener?.bundleId !== "com.linear",
      browser: "Linear",
    },
    {
      match: "*junco.dev/*",
      browser: firefox_personal,
    },
    {
      match: "*github.com/*/nixpkgs/*",
      browser: firefox_personal,
    },
    {
      match: /openai\.com/,
      browser: firefox_personal,
    },
    {
      match: (_url, { opener }) => opener?.bundleId !== "com.slack",
      browser: firefox_bitfreighter,
    },
    {
      match: /bitfreighter/,
      browser: firefox_bitfreighter,
    },
    {
      match: /amazonaws\.com/,
      browser: firefox_bitfreighter,
    },
  ],
};
