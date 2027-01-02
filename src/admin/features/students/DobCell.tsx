import { useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { toast } from "sonner";
import { Pencil } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import { getSupabaseClient } from "@/lib/supabase/client";

/** A student's date of birth with an edit button. The database decides who may save. */
export default function DobCell({ studentId, name, dob }: { studentId: string; name: string; dob: string | null }) {
  const queryClient = useQueryClient();
  const [open, setOpen] = useState(false);
  const [value, setValue] = useState("");
  const [saving, setSaving] = useState(false);
  const today = new Date().toLocaleDateString("en-CA"); // YYYY-MM-DD, local time

  async function save(event: React.FormEvent) {
    event.preventDefault();
    if (!value) return;
    setSaving(true);
    const { error } = await getSupabaseClient().rpc("set_student_dob", { p_student_id: studentId, p_dob: value });
    setSaving(false);
    if (error) {
      toast.error(error.message);
      return;
    }
    toast.success("Date of birth saved");
    setOpen(false);
    queryClient.invalidateQueries({ queryKey: ["students"] });
  }

  return (
    <div className="flex items-center gap-1">
      <span className={dob ? "" : "text-muted-foreground"}>
        {dob ? dob.split("-").reverse().join("-") : "Not set"}
      </span>
      <Button
        type="button"
        variant="ghost"
        size="icon"
        aria-label={`Edit date of birth of ${name}`}
        onClick={() => {
          setValue(dob ?? "");
          setOpen(true);
        }}
      >
        <Pencil className="h-4 w-4" />
      </Button>
      <Dialog open={open} onOpenChange={setOpen}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>Date of birth of {name}</DialogTitle>
          </DialogHeader>
          <form onSubmit={save} className="space-y-3">
            <Input
              type="date"
              aria-label="Date of birth"
              min="1950-01-01"
              max={today}
              required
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
