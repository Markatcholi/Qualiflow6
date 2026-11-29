import { redirect } from "next/navigation";

export default function QmsAdministrationPage() {
  redirect("/admin/master-data#user-administration");
}
