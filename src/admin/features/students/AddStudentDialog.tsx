import { useState } from "react";
import { useForm } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { z } from "zod";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { toast } from "sonner";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
  DialogTrigger,
} from "@/components/ui/dialog";
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import {
  Form,
  FormControl,
  FormField,
  FormItem,
  FormLabel,
  FormMessage,
} from "@/components/ui/form";
import { getSupabaseClient } from "@/lib/supabase/client";

const GENDERS = ["Male", "Female", "Other"];

const studentSchema = z
  .object({
    admission_no: z.string().optional(),
    full_name: z.string().trim().min(1, "Name is required"),
    dob: z.string().optional(),
    gender: z.string().optional(),
    section_id: z.string().min(1, "Section is required"),
    guardian_name: z.string().optional(),
    guardian_phone: z.string().optional(),
  })
  .refine((v) => !v.guardian_phone?.trim() || v.guardian_name?.trim(), {
    path: ["guardian_name"],
    message: "Enter a guardian name so the phone number is saved",
  });

type StudentValues = z.infer<typeof studentSchema>;

interface AddStudentDialogProps {
  academicYearId: string;
  /** Principal or accountant. Anyone else is a teacher, limited to their own classes. */
  isOffice: boolean;
}

export default function AddStudentDialog({ academicYearId, isOffice }: AddStudentDialogProps) {
  const supabase = getSupabaseClient();
  const queryClient = useQueryClient();
  const [open, setOpen] = useState(false);

  // The database decides which sections this login may admit into.
  const { data: sections } = useQuery({
    queryKey: ["admissible_sections", academicYearId],
    queryFn: async () => {
      const [all, allowed] = await Promise.all([
        supabase
          .from("sections")
          .select("id, name, classes!inner(name, academic_year_id)")
          .eq("classes.academic_year_id", academicYearId),
        supabase.rpc("admissible_section_ids"),
      ]);
      if (all.error) throw all.error;
      if (allowed.error) throw allowed.error;
      const ids = new Set(allowed.data);
      return all.data.filter((s) => ids.has(s.id));
    },
  });

  const form = useForm<StudentValues>({
    resolver: zodResolver(studentSchema),
    defaultValues: {
      admission_no: "",
      full_name: "",
      dob: "",
      gender: "",
      section_id: "",
      guardian_name: "",
      guardian_phone: "",
    },
  });

  async function onSubmit(values: StudentValues) {
    const { data: admissionNo, error } = await supabase.rpc("admit_student", {
      p_section_id: values.section_id,
      p_full_name: values.full_name,
      p_admission_no: values.admission_no?.trim() || undefined,
      p_dob: values.dob || undefined,
      p_gender: values.gender || undefined,
      p_guardian_name: values.guardian_name?.trim() || undefined,
      p_guardian_phone: values.guardian_phone?.trim() || undefined,
    });

    if (error) {
      toast.error(
        error.code === "23505"
          ? "That admission number is already in use — try leaving it blank to auto-generate."
          : error.message,
      );
      return;
    }

    toast.success(`Student admitted (${admissionNo})`);
    setOpen(false);
    form.reset();
    queryClient.invalidateQueries({ queryKey: ["students"] });
  }

  if (!isOffice && !sections?.length) {
    // Nothing while loading, so the button does not flash for a teacher with no class.
    return sections ? (
      <p className="text-sm text-muted-foreground max-w-xs text-right">
        You can add students once the office assigns you a class.
      </p>
    ) : null;
  }

  return (
    <Dialog open={open} onOpenChange={setOpen}>
      <DialogTrigger asChild>
        <Button>Add student</Button>
      </DialogTrigger>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>Admit student</DialogTitle>
        </DialogHeader>
        <Form {...form}>
          <form onSubmit={form.handleSubmit(onSubmit)} className="space-y-4">
            <FormField
              control={form.control}
              name="admission_no"
              render={({ field }) => (
                <FormItem>
                  <FormLabel>Admission number (optional)</FormLabel>
                  <FormControl>
                    <Input placeholder="Leave blank to auto-generate" {...field} />
                  </FormControl>
                  <FormMessage />
                </FormItem>
              )}
            />
            <FormField
              control={form.control}
              name="full_name"
              render={({ field }) => (
                <FormItem>
                  <FormLabel>Full name</FormLabel>
                  <FormControl>
                    <Input {...field} />
                  </FormControl>
                  <FormMessage />
                </FormItem>
              )}
            />
            <div className="grid grid-cols-2 gap-4">
              <FormField
                control={form.control}
                name="dob"
                render={({ field }) => (
                  <FormItem>
                    <FormLabel>Date of birth</FormLabel>
                    <FormControl>
                      <Input type="date" {...field} />
                    </FormControl>
                    <FormMessage />
                  </FormItem>
                )}
              />
              <FormField
                control={form.control}
                name="gender"
                render={({ field }) => (
                  <FormItem>
                    <FormLabel>Gender</FormLabel>
                    <Select onValueChange={field.onChange} value={field.value}>
                      <FormControl>
                        <SelectTrigger>
                          <SelectValue placeholder="Select gender" />
                        </SelectTrigger>
                      </FormControl>
                      <SelectContent>
                        {GENDERS.map((gender) => (
                          <SelectItem key={gender} value={gender}>
                            {gender}
                          </SelectItem>
                        ))}
                      </SelectContent>
                    </Select>
                    <FormMessage />
                  </FormItem>
                )}
              />
            </div>
            <FormField
              control={form.control}
              name="section_id"
              render={({ field }) => (
                <FormItem>
                  <FormLabel>Section</FormLabel>
                  <Select onValueChange={field.onChange} value={field.value}>
                    <FormControl>
                      <SelectTrigger>
                        <SelectValue placeholder="Select a section" />
                      </SelectTrigger>
                    </FormControl>
                    <SelectContent>
                      {sections?.map((s) => (
                        <SelectItem key={s.id} value={s.id}>
                          {(s.classes as unknown as { name: string }).name} - {s.name}
                        </SelectItem>
                      ))}
                    </SelectContent>
                  </Select>
                  <FormMessage />
                </FormItem>
              )}
            />
            <div className="grid grid-cols-2 gap-4">
              <FormField
                control={form.control}
                name="guardian_name"
                render={({ field }) => (
                  <FormItem>
                    <FormLabel>Guardian name (optional)</FormLabel>
                    <FormControl>
                      <Input {...field} />
                    </FormControl>
                    <FormMessage />
                  </FormItem>
                )}
              />
              <FormField
                control={form.control}
                name="guardian_phone"
                render={({ field }) => (
                  <FormItem>
                    <FormLabel>Guardian phone</FormLabel>
                    <FormControl>
                      <Input {...field} />
                    </FormControl>
                    <FormMessage />
                  </FormItem>
                )}
              />
            </div>
            <Button type="submit" className="w-full" disabled={form.formState.isSubmitting}>
              {form.formState.isSubmitting ? "Saving…" : "Admit student"}
            </Button>
          </form>
        </Form>
      </DialogContent>
    </Dialog>
  );
}
