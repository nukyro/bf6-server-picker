using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Net.Http;
using System.Threading.Tasks;
using System.Text.RegularExpressions;

namespace Bf6ServerPicker
{
    // One measurement per regional endpoint even when several cities share it.
    public static class LatencyProbe
    {
        private static HttpClient NewClient(bool useProxy)
        {
            return new HttpClient(new HttpClientHandler { UseProxy = useProxy, AllowAutoRedirect = false })
                { Timeout = TimeSpan.FromSeconds(4) };
        }

        private static readonly HttpClient system = NewClient(true);
        private static readonly HttpClient direct = NewClient(false);

        public static async Task<string> ServersAsync(string region)
        {
            if (!Regex.IsMatch(region, @"\A[a-z]{2,4}\z")) throw new ArgumentException("region");
            string url = "https://api.gametools.network/bf6/servers/?region=" + region;
            try
            {
                var response = await system.GetStringAsync(url).ConfigureAwait(false);
                if (response.TrimStart().StartsWith("{")) return response;
            }
            catch (HttpRequestException) { }
            catch (TaskCanceledException) { }
            return await direct.GetStringAsync(url).ConfigureAwait(false);
        }

        public static async Task<int> MeasureAsync(string region)
        {
            if (!Regex.IsMatch(region, @"\A[a-z]{2}-[a-z]+-[0-9]+\z")) return -1;
            var url = "https://dynamodb." + region + ".amazonaws.com/ping";
            var value = await Run(system, url).ConfigureAwait(false);
            if (value > 0) return value;
            return await Run(direct, url).ConfigureAwait(false);
        }

        private static async Task<int> Run(HttpClient client, string url)
        {
            var times = new List<int>();
            for (int i = 0; i < 4; i++)
            {
                try
                {
                    var clock = Stopwatch.StartNew();
                    using (var response = await client.GetAsync(url).ConfigureAwait(false))
                    {
                        if (!response.IsSuccessStatusCode) break;
                        var body = await response.Content.ReadAsStringAsync().ConfigureAwait(false);
                        if (!body.StartsWith("healthy:", StringComparison.OrdinalIgnoreCase)) break;
                        if (i > 0) times.Add(Math.Max(1, (int)clock.ElapsedMilliseconds));
                    }
                }
                catch (HttpRequestException) { break; }
                catch (TaskCanceledException) { break; }
                await Task.Delay(130).ConfigureAwait(false);
            }
            if (times.Count == 0) return -1;
            times.Sort();
            return times[times.Count / 2];
        }
    }
}
