package qa.com.elements.customer;

import android.app.AlertDialog;
import android.text.InputFilter;
import android.text.InputType;
import android.view.View;
import android.view.WindowManager;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.RadioButton;
import android.widget.RadioGroup;
import android.widget.ScrollView;

import org.json.JSONException;
import org.json.JSONObject;

import java.util.function.Consumer;

/** Only presented when the website explicitly requires a new customer profile. */
final class GoogleRegistration {
    private GoogleRegistration() {}

    static AlertDialog show(ElementsActivity owner, Consumer<JSONObject> submit, Runnable cancel) {
        ScrollView scroll = new ScrollView(owner);
        LinearLayout fields = owner.stack();
        fields.setLayoutDirection(owner.arabic ? View.LAYOUT_DIRECTION_RTL : View.LAYOUT_DIRECTION_LTR);
        owner.pad(fields,20,12);
        scroll.addView(fields);
        int name = InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PERSON_NAME;
        EditText first = field(fields,owner.t("First name","الاسم الأول"),name,120);
        EditText last = field(fields,owner.t("Last name","اسم العائلة"),name,120);
        EditText phone = field(fields,owner.t("Mobile with country code","الجوال مع رمز الدولة"),
                InputType.TYPE_CLASS_PHONE,24);
        EditText age = field(fields,owner.t("Age (18 or older)","العمر (١٨ سنة أو أكثر)"),
                InputType.TYPE_CLASS_NUMBER,3);

        RadioGroup group = new RadioGroup(owner);
        RadioButton male = option(group,owner.t("Male","ذكر"));
        RadioButton female = option(group,owner.t("Female","أنثى"));
        fields.addView(group);

        AlertDialog dialog = new AlertDialog.Builder(owner)
                .setTitle(owner.t("Complete your Elements account","أكمل بيانات حساب إليمنتس"))
                .setView(scroll)
                .setNegativeButton(android.R.string.cancel,(d,which) -> cancel.run())
                .setPositiveButton(owner.t("Create account","إنشاء حساب"),null)
                .setOnCancelListener(d -> cancel.run()).create();
        dialog.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        dialog.show();
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(button -> {
            String given = first.getText().toString().trim();
            String family = last.getText().toString().trim();
            String mobile = GoogleContract.digits(phone.getText().toString().trim());
            String years = GoogleContract.digits(age.getText().toString().trim());
            if (given.isEmpty() || family.isEmpty() || mobile.isEmpty() || !years.matches("[0-9]{1,3}")
                    || Integer.parseInt(years) < 18 || !(male.isChecked() || female.isChecked())) {
                invalid(owner,dialog);
                return;
            }
            try {
                JSONObject data = new JSONObject().put("first_name",given).put("last_name",family)
                        .put("phone",mobile).put("phone_country","QA").put("age",years)
                        .put("sex",male.isChecked() ? "male" : "female");
                button.setEnabled(false);
                submit.accept(data);
            } catch (JSONException invalidFields) { invalid(owner,dialog); }
        });
        return dialog;
    }

    static void invalid(ElementsActivity owner, AlertDialog dialog) {
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setEnabled(true);
        owner.message(owner.t("Check your name, age, gender and mobile number.",
                "تحقق من الاسم والعمر والجنس ورقم الجوال."));
    }

    private static EditText field(LinearLayout parent, String label, int type, int length) {
        EditText field = new EditText(parent.getContext());
        field.setInputType(type);
        field.setSingleLine();
        field.setSaveEnabled(false);
        field.setHint(label);
        field.setFilters(new InputFilter[]{new InputFilter.LengthFilter(length)});
        parent.addView(field);
        return field;
    }

    private static RadioButton option(RadioGroup group, String label) {
        RadioButton choice = new RadioButton(group.getContext());
        choice.setId(View.generateViewId());
        choice.setSaveEnabled(false);
        choice.setText(label);
        group.addView(choice);
        return choice;
    }
}
