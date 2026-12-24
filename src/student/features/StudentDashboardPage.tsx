import { useQuery } from "@tanstack/react-query";
import { GraduationCap, School, Wallet } from "lucide-react";
import { StatusBadge } from "@/components/StatusBadge";
import { getSupabaseClient } from "@/lib/supabase/client";
import { formatMinor } from "@/lib/finance/money";

export interface StudentRecord {
  full_name: string;
  admission_no: string;
  class_name: string;
  section_name: string;
  results: {
    id: string;
    term_name: string;
    total_obtained: number | null;
    total_max: number | null;
    percentage: number | null;
    overall_grade: string | null;
  }[];
  dues: { id: string; period_month: string; amount_due_minor: number; status: string }[];
}

/**
 * Everything here comes from get_my_student_record(), which returns null
 * unless the principal has linked this login to a student record. This page
 * reads no table directly, and the role alone grants no table access.
 */
export default function StudentDashboardPage() {
  const supabase = getSupabaseClient();
  const {
    data: record,
    isLoading,
    isError,
  } = useQuery({
    queryKey: ["my_student_record"],
    queryFn: async () => {
      const { data, error } = await supabase.rpc("get_my_student_record");
      if (error) throw error;
      return data as unknown as StudentRecord | null;
    },
  });

  if (isLoading) {
    return (
      <p className="text-muted-foreground" role="status">
        Loading…
      </p>
    );
  }

  if (isError) {
    return (
      <p className="text-destructive" role="alert">
        Could not load your record. Refresh the page to try again.
      </p>
    );
  }

  if (!record) {
    return (
      <div className="card-elevated p-10 flex flex-col items-center text-center gap-3">
        <div className="w-14 h-14 rounded-full bg-primary/10 flex items-center justify-center">
          <School className="w-7 h-7 text-primary" aria-hidden="true" />
        </div>
        <h1 className="font-heading font-semibold text-lg text-foreground">
          Please contact the school office
        </h1>
        <p className="text-muted-foreground text-sm max-w-sm">
          Your login isn't linked to a student record yet. The school office can link it for you.
        </p>
      </div>
    );
  }

  return (
    <div className="space-y-6">
      <div>
        <h1 className="font-heading font-bold text-2xl text-foreground">{record.full_name}</h1>
        <p className="text-muted-foreground">
          {record.admission_no} · {record.class_name} - {record.section_name}
        </p>
      </div>

      <div className="grid gap-6 md:grid-cols-2">
        <section className="space-y-3">
          <h2 className="font-heading font-semibold text-lg flex items-center gap-2">
            <GraduationCap className="w-4 h-4 text-primary" aria-hidden="true" />
            Results
          </h2>
          {record.results.length === 0 && (
            <p className="text-muted-foreground text-sm">No published results yet.</p>
          )}
          {record.results.map((r) => (
            <div key={r.id} className="card-elevated p-3">
              <div className="font-medium">{r.term_name}</div>
              <div className="text-sm text-muted-foreground">
                {r.total_obtained}/{r.total_max} ({r.percentage?.toFixed(1)}%) — Grade{" "}
                {r.overall_grade}
              </div>
            </div>
          ))}
        </section>

        <section className="space-y-3">
          <h2 className="font-heading font-semibold text-lg flex items-center gap-2">
            <Wallet className="w-4 h-4 text-primary" aria-hidden="true" />
            Outstanding Fees
          </h2>
          {record.dues.length === 0 && (
            <p className="text-muted-foreground text-sm">No dues outstanding.</p>
          )}
          {record.dues.map((d) => (
            <div key={d.id} className="card-elevated p-3 flex items-center justify-between">
              <span className="text-sm">{d.period_month}</span>
              <div className="flex items-center gap-2">
                <span className="text-sm font-medium">{formatMinor(d.amount_due_minor)}</span>
                <StatusBadge status={d.status} />
              </div>
            </div>
          ))}
        </section>
      </div>
    </div>
  );
}
