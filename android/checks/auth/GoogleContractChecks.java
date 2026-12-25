package qa.com.elements.customer;

import java.util.List;

/** Offline JVM checks. Compile with GoogleContract.java. All inputs are synthetic. */
public final class GoogleContractChecks {
    private static int count;
    private static void check(boolean ok, String label) {
        if (!ok) throw new AssertionError(label);
        count++;
    }

    public static void main(String[] args) throws Exception {
        String root = GoogleContract.ROOT;
        check(GoogleContract.loginPage(root + "sign-in/?lang=ar"),"Arabic sign in");
        check(GoogleContract.loginPage(root + "register?lang=en"),"English registration");
        for (String invalid : new String[]{null, "/", "https://example.invalid/events/sign-in/",
                "http://elements.com.qa/events/sign-in/", "https://user@elements.com.qa/events/sign-in/",
                root+"sign-in/google/", root+"sign-in/apple/", root+"register/../sign-in/",
                root+"profile/",root+"sign-in%2f",root+"api/mobile/v1/google/begin"}) {
            check(!GoogleContract.loginPage(invalid),"login origin and exact path");
        }

        String zero = "0".repeat(64);
        String proof = GoogleContract.verifier();
        check(GoogleContract.token(proof) && !proof.equals(GoogleContract.verifier()),"fresh verifier");
        check(GoogleContract.challenge(zero).equals("60e05bd1b195af2f94112fa7197a5c88"
                + "289058840ce7c6df9693756bc6250f55"),"challenge over ASCII hex verifier");
        String begin = GoogleContract.API+"google/begin?handle="+zero;
        check(GoogleContract.start(zero,begin,600),"expected start");
        check(!GoogleContract.start(zero,begin,0) && !GoogleContract.start(zero,begin,601),"bounded expiry");
        check(!GoogleContract.start(proof,begin,600),"handle mismatch");
        check(!GoogleContract.start(zero,begin+"&next=https://example.invalid",600),"no extra parameters");
        check(!GoogleContract.start(zero,begin.replace("elements.com.qa","example.invalid"),600),"exact origin");
        check(!GoogleContract.start(zero,begin.replace("https:","http:"),600),"no downgrade");

        var pending = new GoogleContract.Pending<Object>();
        String signal = "elements-experience://google-return";
        check(pending.take(signal) == null,"unrequested callback ignored");
        Object login = new Object();
        pending.arm(login);
        for (String malformed : new String[]{null,signal+"/",signal+"?id=customer",signal+"#done",
                signal+":443",signal.replace("google","payment")}) {
            check(pending.take(malformed) == null && pending.get() == login,"callback carries no data");
        }
        check(pending.take(signal) == login && pending.take(signal) == null,"at most one return");
        pending.arm(login);
        pending.clear();
        check(pending.take(signal) == null,"cancelled callback ignored");

        check(GoogleContract.customer("signed_in","customer"),"customer accepted");
        check(!GoogleContract.customer("signed_in","admin") && !GoogleContract.customer("signed_in","host")
                && !GoogleContract.customer("needs_profile","customer"),"no privileged or incomplete session");
        String key = GoogleContract.SESSION;
        String fields = "; expires=Thu, 01 Jan 2037 00:00:00 GMT; Max-Age=43200; path=/events/; secure; HttpOnly; SameSite=Lax";
        String session = key+"="+zero+fields;
        String csrf = GoogleContract.CSRF+"="+proof+fields;
        List<String> headers = List.of(csrf, session);
        check(session.equals(GoogleContract.protectedHeader(headers,key)),"host-only session");
        check(csrf.equals(GoogleContract.protectedHeader(headers,GoogleContract.CSRF)),"csrf pair");
        check(GoogleContract.protectedHeader(List.of(csrf),key)==null,"missing session");
        check(GoogleContract.protectedHeader(List.of(session,session),key)==null,"duplicate session");
        for (String bad : List.of(session.replace(zero,"bad"),session.replace("HttpOnly",""),
                session.replace("/events/","/"),session.replace("secure",""),session+"; Domain=elements.com.qa",
                session+"; Path=/events/",session.replace("43200","43201"),session.replace("Lax","None"),
                session+";\r\nInjected: 1",session.replace("Max-Age=43200",""))) {
            check(GoogleContract.protectedHeader(List.of(bad),key)==null,"reject altered cookie policy");
        }
        check(GoogleContract.replaceable(GoogleContract.cookie(null,key),null),"signed out");
        check(GoogleContract.replaceable(GoogleContract.cookie("x=2; "+key+"="+zero,key),zero),"same revoked cookie");
        check(!GoogleContract.replaceable(proof,zero) && !GoogleContract.replaceable(zero,""),"login changed");
        check(!GoogleContract.replaceable(GoogleContract.cookie(key+"=bad",key),zero),"malformed session");
        check(!GoogleContract.replaceable(GoogleContract.cookie(key+"="+zero+"; "+key+"="+zero,key),zero),"ambiguous session");
        String cart = "sign-in/?next=%2Fcart%2F";
        check(cart.equals(GoogleContract.postLoginPath(null,proof)),"guest cart handoff");
        check(cart.equals(GoogleContract.postLoginPath("/cart/","")),"cart destination");
        check("profile/".equals(GoogleContract.postLoginPath("https://example.invalid","")),"external next ignored");
        check("18".equals(GoogleContract.digits("١٨")),"Arabic digits");
        System.out.println("Google sign-in offline contract checks passed: "+count);
    }
}
