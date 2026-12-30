import { useQuery, useQueryClient } from "@tanstack/react-query";
import { toast } from "sonner";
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

const NONE = "none";

interface SectionRow {
  id: string;
  name: string;
  class_teacher_staff_id: string | null;
  classes: { name: string; sort_order: number | null };
}

interface StaffRow {
  id: string;
  profiles: {
    email: string | null;
    full_name: string | null;
    is_active: boolean;
    user_roles: { role: string }[];
  } | null;
}

function staffName(staff: StaffRow) {
  const { full_name, email } = staff.profiles ?? {};
  return full_name ? `${full_name} (${email})` : email;
}

function isTeacher(staff: StaffRow) {
  return !!staff.profiles?.is_active && staff.profiles.user_roles.some((r) => r.role === "teacher");
}

export default function ClassTeachers({ academicYearId }: { academicYearId: string }) {
  const supabase = getSupabaseClient();
  const queryClient = useQueryClient();

  const { data: sections } = useQuery({
    queryKey: ["class_teachers", academicYearId],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("sections")
        .select("id, name, class_teacher_staff_id, classes!inner(name, sort_order, academic_year_id)")
        .eq("classes.academic_year_id", academicYearId);
      if (error) throw error;
      return (data as unknown as SectionRow[]).sort(
        (a, b) =>
          (a.classes.sort_order ?? 0) - (b.classes.sort_order ?? 0) ||
          a.classes.name.localeCompare(b.classes.name, undefined, { numeric: true }) ||
          a.name.localeCompare(b.name),
      );
    },
  });

  const { data: staff } = useQuery({
    queryKey: ["class_teacher_staff"],
    queryFn: async () => {
      const { data, error } = await supabase
        .from("staff")
        .select("id, profiles(email, full_name, is_active, user_roles(role))");
      if (error) throw error;
      return data as unknown as StaffRow[];
    },
  });

  const teachers = (staff ?? [])
    .filter(isTeacher)
    .sort((a, b) => (staffName(a) ?? "").localeCompare(staffName(b) ?? ""));

  async function setClassTeacher(sectionId: string, staffId: string | null) {
    const { data, error } = await supabase
      .from("sections")
      .update({ class_teacher_staff_id: staffId })
      .eq("id", sectionId)
      .select("id");
    // An update the access rules refuse changes no row and reports no error.
    if (error || !data?.length) {
      toast.error(error?.message ?? "Only the principal can set a class teacher");
      return;
    }
    toast.success(staffId ? "Class teacher saved" : "Class teacher removed");
    queryClient.invalidateQueries({ queryKey: ["class_teachers", academicYearId] });
    queryClient.invalidateQueries({ queryKey: ["admissible_sections", academicYearId] });
  }

  return (
    <section className="space-y-3">
      <div>
        <h2 className="font-heading font-bold text-xl text-foreground">Class Teachers</h2>
        <p className="text-muted-foreground">
          One per section, and one teacher can have several. A class teacher can see that section's
          students and add new ones. Entering marks still needs a subject assignment above.
        </p>
      </div>

      {sections?.length === 0 ? (
        <p className="text-muted-foreground text-sm">Add sections under Academic Setup first.</p>
      ) : (
        <div className="bg-card rounded-xl border border-border shadow-sm overflow-hidden">
          <Table>
            <TableHeader>
              <TableRow className="bg-muted/60 hover:bg-muted/60">
                <TableHead>Section</TableHead>
                <TableHead>Class teacher</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {sections?.map((section) => {
                const label = `${section.classes.name} - ${section.name}`;
                const current = staff?.find((s) => s.id === section.class_teacher_staff_id);
                return (
                  <TableRow key={section.id}>
                    <TableCell className="font-medium">{label}</TableCell>
                    <TableCell>
                      <Select
                        value={section.class_teacher_staff_id ?? NONE}
                        onValueChange={(value) =>
                          setClassTeacher(section.id, value === NONE ? null : value)
                        }
                      >
                        <SelectTrigger className="max-w-sm" aria-label={`Class teacher of ${label}`}>
                          <SelectValue />
                        </SelectTrigger>
                        <SelectContent>
                          <SelectItem value={NONE}>No class teacher</SelectItem>
                          {current && !isTeacher(current) && (
                            <SelectItem value={current.id} disabled>
                              {staffName(current)} (no longer a teacher)
                            </SelectItem>
                          )}
                          {teachers.map((t) => (
                            <SelectItem key={t.id} value={t.id}>
                              {staffName(t)}
                            </SelectItem>
                          ))}
                        </SelectContent>
                      </Select>
                    </TableCell>
                  </TableRow>
                );
              })}
            </TableBody>
          </Table>
        </div>
      )}
    </section>
  );
}
