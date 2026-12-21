import { Card, CardContent } from "@/components/ui/card";
import { tfNow } from "@/lib/i18n/now";

export function StatTile({ label, value, hint, tone }: { label: string; value: string; hint?: string; tone?: string }) {
  return (
    <Card size="sm" className="gap-1">
      <CardContent>
        <p className="text-muted-foreground text-xs">{label}</p>
        <p className={`font-semibold text-lg ${tone === "red" ? "text-destructive" : ""}`}>{value}</p>
        {hint && <p className={`text-xs ${tone === "red" ? "text-destructive" : "text-muted-foreground"}`}>{hint}</p>}
      </CardContent>
    </Card>
  );
}

// formatBacklog 把积压毫秒数渲染成人看得懂的量级。
export function formatBacklog(ms: number): string {
  if (!ms) return "—";
  if (ms < 60_000) return tfNow("ntf.i055", "{ms} 秒", { ms: Math.round(ms / 1000) });
  if (ms < 3_600_000) return tfNow("ntf.i056", "{000} 分钟", { "000": Math.round(ms / 60_000) });
  return tfNow("ntf.i057", "{tofixed} 小时", { tofixed: (ms / 3_600_000).toFixed(1) });
}
