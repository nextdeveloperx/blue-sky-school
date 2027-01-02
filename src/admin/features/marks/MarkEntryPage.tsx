import { useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import { getSupabaseClient } from "@/lib/supabase/client";

interface SectionInfo {
  name: string;
  classes: { name: string; sort_order: number | null } | null;
}

interface Choice {
  key: string; // `${section_id}|${subject_id}`
  label: string;
  sortOrder: number;
}

export default function MarkEntryPage() {
  const supabase = getSupabaseClient();
  const queryClient = useQueryClient();

  const [termId, setTermId] = useState("");
  const [choiceKey, setChoiceKey] = useState("");
  // Keyed by term, section, subject and student, so a score typed for one
  // subject can never be saved under another.
  const [scoreInputs, setScoreInputs] = useState<Record<string, { raw: string; max: string }>>({});

  const { data: currentYear } = useQuery({
    queryKey: ["current_academic_year"],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("academic_years")
        .select("*")
        .eq("is_current", true)
        .maybeSingle();
      if (error) throw error;
      return data;
    },
  });

  const { data: terms } = useQuery({
    queryKey: ["exam_terms", currentYear?.id, "open"],
    enabled: !!currentYear,
    queryFn: async () => {
      const { data, error } = await supabase
        .from("exam_terms")
        .select("*")
        .eq("academic_year_id", currentYear!.id)
        .eq("status", "open");
      if (error) throw error;
      return data;
    },
  });

  // Every subject of the sections where this teacher is class teacher, plus the
  // section + subject pairs assigned to them. The database enforces the same.
  const { data: choices, isError: choicesError } = useQuery({
    queryKey: ["mark_choices", currentYear?.id],
    enabled: !!currentYear,
    queryFn: async (): Promise<Choice[]> => {
      const staff = await supabase.rpc("current_staff_id");
      if (staff.error) throw staff.error;
      if (!staff.data) return [];

      const [homeroom, subjects, assigned] = await Promise.all([
        supabase
          .from("sections")
          .select("id, name, classes!inner(name, sort_order, academic_year_id)")
          .eq("class_teacher_staff_id", staff.data)
          .eq("classes.academic_year_id", currentYear!.id),
        supabase.from("subjects").select("id, name").eq("academic_year_id", currentYear!.id),
        supabase
          .from("teacher_subject_assignments")
          .select("section_id, subject_id, sections(name, classes(name, sort_order)), subjects(name)")
          .eq("teacher_staff_id", staff.data)
          .eq("academic_year_id", currentYear!.id)
          .is("effective_to", null),
      ]);
      if (homeroom.error) throw homeroom.error;
      if (subjects.error) throw subjects.error;
      if (assigned.error) throw assigned.error;

      const byKey = new Map<string, Choice>();
      const add = (sectionId: string, subjectId: string, section: SectionInfo, subject: string) =>
        byKey.set(`${sectionId}|${subjectId}`, {
          key: `${sectionId}|${subjectId}`,
          label: `${section.classes?.name} - ${section.name} · ${subject}`,
          sortOrder: section.classes?.sort_order ?? 0,
        });
      for (const row of homeroom.data) {
        for (const subject of subjects.data) {
          add(row.id, subject.id, row as unknown as SectionInfo, subject.name);
        }
      }
      for (const row of assigned.data) {
        const subject = row.subjects as unknown as { name: string } | null;
        add(row.section_id, row.subject_id, row.sections as unknown as SectionInfo, subject?.name ?? "");
      }
      return [...byKey.values()].sort(
        (a, b) => a.sortOrder - b.sortOrder || a.label.localeCompare(b.label, undefined, { numeric: true }),
      );
    },
  });

  const [sectionId, subjectId] = choiceKey.split("|");

  const { data: students } = useQuery({
    queryKey: ["students_for_marks", sectionId],
    enabled: !!sectionId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from("students")
        .select("id, full_name, admission_no")
        .eq("current_section_id", sectionId)
        .eq("status", "active")
        .order("full_name");
      if (error) throw error;
      return data;
    },
  });

  const { data: existingMarks } = useQuery({
    queryKey: ["existing_marks", termId, subjectId],
    enabled: !!termId && !!subjectId,
    queryFn: async () => {
      const { data, error } = await supabase
        .from("marks")
        .select("*")
        .eq("exam_term_id", termId)
        .eq("subject_id", subjectId);
      if (error) throw error;
      return data;
    },
  });

  const inputKey = (studentId: string) => `${termId}|${choiceKey}|${studentId}`;

  function getInput(studentId: string) {
    const existing = existingMarks?.find((m) => m.student_id === studentId);
    const override = scoreInputs[inputKey(studentId)];
    return {
      raw: override?.raw ?? (existing ? String(existing.raw_score) : ""),
      max: override?.max ?? (existing ? String(existing.max_score) : "100"),
    };
  }

  async function saveMark(studentId: string) {
    if (!termId || !sectionId || !subjectId) return;
    const input = getInput(studentId);
    const raw = Number(input.raw);
    const max = Number(input.max);
    if (input.raw === "" || !Number.isFinite(raw) || !Number.isFinite(max) || max <= 0 || raw < 0 || raw > max) {
      toast.error("Enter a valid score (0 ≤ raw ≤ max)");
      return;
    }

    const existing = existingMarks?.find((m) => m.student_id === studentId);
    const staffId = (await supabase.rpc("current_staff_id")).data as string;

    if (existing) {
      // RLS hides a locked row from the update instead of failing it, so ask
      // for the row back to know whether anything was saved.
      const { data, error } = await supabase
        .from("marks")
        .update({ raw_score: raw, max_score: max, updated_by: staffId, updated_at: new Date().toISOString() })
        .eq("id", existing.id)
        .select("id");
      if (error || !data?.length) {
        toast.error(error?.message ?? "Not saved. Approved results can only be changed by the principal.");
        return;
      }
    } else {
      const { error } = await supabase.from("marks").insert({
        student_id: studentId,
        section_id: sectionId,
        subject_id: subjectId,
        exam_term_id: termId,
        raw_score: raw,
        max_score: max,
        entered_by: staffId,
      });
      if (error) {
        toast.error(error.message);
        return;
      }
    }

    toast.success("Saved");
    queryClient.invalidateQueries({ queryKey: ["existing_marks", termId, subjectId] });
  }

  const noTerm = terms?.length === 0;
  const noChoice = choices?.length === 0;

  return (
    <div className="space-y-6">
      <div>
        <h1 className="font-heading font-bold text-2xl text-foreground">Marks Entry</h1>
        <p className="text-muted-foreground">
          A class teacher can enter every subject of their class. Other teachers enter the subjects
          assigned to them.
        </p>
      </div>

      <div className="flex gap-2 items-end flex-wrap">
        <Select value={termId} onValueChange={setTermId} disabled={!terms?.length}>
          <SelectTrigger className="w-48" aria-label="Exam term">
            <SelectValue placeholder={noTerm ? "No open exam term" : "Exam term"} />
          </SelectTrigger>
          <SelectContent>
            {terms?.map((t) => (
              <SelectItem key={t.id} value={t.id}>
                {t.name}
              </SelectItem>
            ))}
          </SelectContent>
        </Select>
        <Select value={choiceKey} onValueChange={setChoiceKey} disabled={!choices?.length}>
          <SelectTrigger className="w-64" aria-label="Section and subject">
            <SelectValue placeholder={noChoice ? "No class or subject" : "Section + Subject"} />
          </SelectTrigger>
          <SelectContent>
            {choices?.map((c) => (
              <SelectItem key={c.key} value={c.key}>
                {c.label}
              </SelectItem>
            ))}
          </SelectContent>
        </Select>
      </div>

      {noTerm && (
        <p className="text-sm text-muted-foreground">
          Marks can be entered once the principal adds an exam term under Exam Terms.
        </p>
      )}
      {noChoice && (
        <p className="text-sm text-muted-foreground">
          You have no class or subject yet. Ask the principal to set one under Teacher Assignments.
        </p>
      )}
      {choicesError && (
        <p className="text-sm text-destructive" role="alert">
          Could not load your classes — try refreshing the page.
        </p>
      )}

      {termId && sectionId && subjectId && students?.length === 0 && (
        <p className="text-sm text-muted-foreground">No students in this section yet.</p>
      )}

      {termId && sectionId && subjectId && !!students?.length && (
        <Table>
          <TableHeader>
            <TableRow>
              <TableHead>Student</TableHead>
              <TableHead>Raw score</TableHead>
              <TableHead>Max score</TableHead>
              <TableHead />
            </TableRow>
          </TableHeader>
          <TableBody>
            {students.map((s) => {
              const input = getInput(s.id);
              const set = (patch: Partial<typeof input>) =>
                setScoreInputs((prev) => ({ ...prev, [inputKey(s.id)]: { ...input, ...patch } }));
              return (
                <TableRow key={s.id}>
                  <TableCell>
                    {s.full_name} ({s.admission_no})
                  </TableCell>
                  <TableCell>
                    <Input
                      type="number"
                      className="w-24"
                      aria-label={`Score of ${s.full_name}`}
                      value={input.raw}
                      onChange={(e) => set({ raw: e.target.value })}
                    />
                  </TableCell>
                  <TableCell>
                    <Input
                      type="number"
                      className="w-24"
                      aria-label={`Max score of ${s.full_name}`}
                      value={input.max}
                      onChange={(e) => set({ max: e.target.value })}
                    />
                  </TableCell>
                  <TableCell>
                    <Button size="sm" onClick={() => saveMark(s.id)}>
                      Save
                    </Button>
                  </TableCell>
                </TableRow>
              );
            })}
          </TableBody>
        </Table>
      )}
    </div>
  );
}
