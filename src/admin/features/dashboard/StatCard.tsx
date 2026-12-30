export function StatCard({ label, value }: { label: string; value: string | number }) {
  return (
    <div className="card-elevated p-4">
      <p className="text-sm text-muted-foreground">{label}</p>
      <p className="font-heading font-bold text-2xl text-foreground">{value}</p>
    </div>
  );
}
