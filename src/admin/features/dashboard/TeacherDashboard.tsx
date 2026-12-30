import { useQuery } from "@tanstack/react-query";
import { Link } from "react-router-dom";
import { ClipboardList, PenSquare, Users } from "lucide-react";
import { Button } from "@/components/ui/button";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import { getSupabaseClient } from "@/lib/supabase/client";
import { StatCard } from "./StatCard";

interface SectionInfo {
  name: string;
  classes: { name: string; sort_order: number | null } | null;
}

interface MyClass {
  id: string;
  label: string;
  sortOrder: number;
  isClassTeacher: boolean;
  subjects: string[];
  students: number;
}

export default function TeacherDashboard() {
  const supabase = getSupabaseClient();

  const { data: classes, isError } = useQuery({
    queryKey: ["teacher_dashboard"],
    queryFn: async (): Promise<MyClass[]> => {
      const staff = await supabase.rpc("current_staff_id");
      if (staff.error) throw staff.error;
      const year = await supabase.from("academic_years").select("id").eq("is_current", true).maybeSingle();
      if (year.error) throw year.error;
      if (!staff.data || !year.data) return [];

      const [homeroom, assigned] = await Promise.all([
        supabase
          .from("sections")
          .select("id, name, classes!inner(name, sort_order, academic_year_id)")
          .eq("class_teacher_staff_id", staff.data)
          .eq("classes.academic_year_id", year.data.id),
        supabase
          .from("teacher_subject_assignments")
          .select("section_id, sections(name, classes(name, sort_order)), subjects(name)")
          .eq("teacher_staff_id", staff.data)
          .eq("academic_year_id", year.data.id)
          .is("effective_to", null),
      ]);
      if (homeroom.error) throw homeroom.error;
      if (assigned.error) throw assigned.error;

      const byId = new Map<string, MyClass>();
      const classFor = (id: string, section: SectionInfo) => {
        const existing = byId.get(id);
        if (existing) return existing;
        const created: MyClass = {
          id,
          label: `${section.classes?.name} - ${section.name}`,
          sortOrder: section.classes?.sort_order ?? 0,
          isClassTeacher: false,
          subjects: [],
          students: 0,
        };
        byId.set(id, created);
        return created;
      };
      for (const row of homeroom.data) {
        classFor(row.id, row as unknown as SectionInfo).isClassTeacher = true;
      }
      for (const row of assigned.data) {
        const mine = classFor(row.section_id, row.sections as unknown as SectionInfo);
        const subject = row.subjects as unknown as { name: string } | null;
        if (subject) mine.subjects.push(subject.name);
      }

      if (byId.size > 0) {
        const students = await supabase
          .from("students")
          .select("current_section_id")
          .eq("status", "active")
          .in("current_section_id", [...byId.keys()]);
        if (students.error) throw students.error;
        for (const row of students.data) {
          const mine = byId.get(row.current_section_id);
          if (mine) mine.students += 1;
        }
      }

      return [...byId.values()].sort(
        (a, b) => a.sortOrder - b.sortOrder || a.label.localeCompare(b.label, undefined, { numeric: true }),
      );
    },
  });

  const shown = (value: number | undefined) => (isError ? "—" : classes ? value ?? 0 : "…");

  return (
    <div className="space-y-6">
      <div>
        <h1 className="font-heading font-bold text-2xl text-foreground">Teacher Dashboard</h1>
        <p className="text-muted-foreground">Your classes and students this academic year.</p>
      </div>

      <div className="grid grid-cols-1 sm:grid-cols-3 gap-4">
        <StatCard label="My classes" value={shown(classes?.length)} />
        <StatCard label="My students" value={shown(classes?.reduce((sum, c) => sum + c.students, 0))} />
        <StatCard label="My subjects" value={shown(new Set(classes?.flatMap((c) => c.subjects)).size)} />
      </div>

      <div className="flex gap-2 flex-wrap">
        <Button asChild variant="outline">
          <Link to="/admin/students">
            <Users className="w-4 h-4" />
            Students
          </Link>
        </Button>
        <Button asChild variant="outline">
          <Link to="/admin/my-roster">
            <ClipboardList className="w-4 h-4" />
            My Roster
          </Link>
        </Button>
        <Button asChild variant="outline">
          <Link to="/admin/marks">
            <PenSquare className="w-4 h-4" />
            Marks Entry
          </Link>
        </Button>
      </div>

      <section className="space-y-2">
        <h2 className="font-heading font-semibold text-lg">My classes</h2>
        {isError ? (
          <p className="text-sm text-destructive" role="alert">
            Could not load your classes — try refreshing the page.
          </p>
        ) : !classes ? (
          <p className="text-sm text-muted-foreground" role="status">
            Loading…
          </p>
        ) : classes.length === 0 ? (
          <p className="text-sm text-muted-foreground">
            No classes yet. Ask the principal to assign you under Teacher Assignments.
          </p>
        ) : (
          <div className="bg-card rounded-xl border border-border shadow-sm overflow-hidden">
            <Table>
              <TableHeader>
                <TableRow className="bg-muted/60 hover:bg-muted/60">
                  <TableHead>Class</TableHead>
                  <TableHead>You teach</TableHead>
                  <TableHead>Students</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {classes.map((c) => (
                  <TableRow key={c.id}>
                    <TableCell className="font-medium">{c.label}</TableCell>
                    <TableCell>
                      {[c.isClassTeacher ? "Class teacher" : null, ...c.subjects].filter(Boolean).join(", ")}
                    </TableCell>
                    <TableCell>{c.students}</TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          </div>
        )}
      </section>
    </div>
  );
}
