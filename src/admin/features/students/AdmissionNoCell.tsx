import { useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { toast } from "sonner";
import { Pencil } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import { getSupabaseClient } from "@/lib/supabase/client";

/** A student's admission number. Only the principal is given the edit button. */
export default function AdmissionNoCell({
  studentId,
  name,
  admissionNo,
  canEdit,
}: {
  studentId: string;
  name: string;
  admissionNo: string;
  canEdit: boolean;
}) {
  const queryClient = useQueryClient();
  const [open, setOpen] = useState(false);
  const [value, setValue] = useState("");
  const [saving, setSaving] = useState(false);

  if (!canEdit) return <>{admissionNo}</>;

  async function save(event: React.FormEvent) {
    event.preventDefault();
    const next = value.trim();
    if (!next) {
      toast.error("Enter an admission number");
      return;
    }
    setSaving(true);
    // RLS hides a row it will not let you change, so ask for the row back.
    const { data, error } = await getSupabaseClient()
      .from("students")
      .update({ admission_no: next })
      .eq("id", studentId)
      .select("id");
    setSaving(false);
    if (error?.code === "23505") {
      toast.error(`Another student already has admission number ${next}`);
      return;
    }
    if (error || !data?.length) {
      toast.error(error?.message ?? "Only the principal can change an admission number");
      return;
    }
    toast.success("Admission number saved");
    setOpen(false);
    queryClient.invalidateQueries({ queryKey: ["students"] });
  }

  return (
    <div className="flex items-center gap-1">
      <span>{admissionNo}</span>
      <Button
        type="button"
        variant="ghost"
        size="icon"
        aria-label={`Edit admission number of ${name}`}
        onClick={() => {
          setValue(admissionNo);
          setOpen(true);
        }}
      >
        <Pencil className="h-4 w-4" />
      </Button>
      <Dialog open={open} onOpenChange={setOpen}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>Admission number of {name}</DialogTitle>
            <DialogDescription>
              Parents use this number to link their account to their child.
            </DialogDescription>
          </DialogHeader>
          <form onSubmit={save} className="space-y-3">
            <Input
              aria-label="Admission number"
              required
              maxLength={40}
              value={value}
              onChange={(e) => setValue(e.target.value)}
            />
            <Button type="submit" className="w-full" disabled={saving}>
              {saving ? "Saving…" : "Save"}
            </Button>
          </form>
        </DialogContent>
      </Dialog>
    </div>
  );
}
