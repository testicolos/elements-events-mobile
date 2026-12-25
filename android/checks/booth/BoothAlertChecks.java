package qa.com.elements.customer;

import java.util.Set;

/** Compile with BoothAlertPolicy.java and run locally. No API or device credentials required. */
public final class BoothAlertChecks {
    private static int count;
    private static void check(boolean ok, String label) {
        if (!ok) throw new AssertionError(label);
        count++;
    }

    public static void main(String[] args) {
        String first = "ee_ticketing_session=" + "a".repeat(64);
        String next = "ee_ticketing_session=" + "b".repeat(64);
        String scope = BoothAlertPolicy.scope(first);
        check(!scope.isEmpty() && !scope.equals(first),"opaque opt-in");
        check(BoothAlertPolicy.matches(scope,first),"signed-in session");
        check(!BoothAlertPolicy.matches(scope,next),"consent does not transfer");
        check(!BoothAlertPolicy.matches(scope,"") && !BoothAlertPolicy.matches("",first),"logout or toggle off");
        check(BoothAlertPolicy.scope(null).isEmpty() && BoothAlertPolicy.scope("malformed").isEmpty()
                && BoothAlertPolicy.scope("ee_ticketing_guest_cart="+"a".repeat(64)).isEmpty(),"ignore guest or malformed");
        check(BoothAlertPolicy.validTap(scope,first,"tap","tap"),"right tap, right session");
        check(!BoothAlertPolicy.validTap(scope,next,"tap","tap"),"account mismatch");
        check(!BoothAlertPolicy.validTap(scope,first,"tap","other"),"forged tap");
        check(!BoothAlertPolicy.validTap(scope,first,"","tap"),"replay after consume");
        check(!BoothAlertPolicy.validTap(scope,first,"tap",null),"missing tap");
        check(!BoothAlertPolicy.validTap("","","",""),"no empty match");

        var none = BoothAlertPolicy.snapshot(first,0,Set.of(),Set.of());
        var yes = BoothAlertPolicy.snapshot(first,1,Set.of("1"),Set.of());
        var no = BoothAlertPolicy.snapshot(first,1,Set.of(),Set.of("1"));
        var other = BoothAlertPolicy.snapshot(first,1,Set.of("2"),Set.of());
        var both = BoothAlertPolicy.snapshot(first,2,Set.of("1"),Set.of("2"));
        var generic = BoothAlertPolicy.snapshot(first,1,Set.of(),Set.of());
        var second = BoothAlertPolicy.snapshot(next,1,Set.of("1"),Set.of());
        var optingIn = new BoothAlertPolicy.Enrollment(scope,5);
        check(!optingIn.accepts(first,4) && !optingIn.accepts(first,5),"pre-consent requests ignored");
        check(!optingIn.accepts(next,6) && !optingIn.accepts("",6),"account switch and logout invalidate enrollment");
        check(optingIn.accepts(first,6) && !yes.hasNew(yes),"old unread decision is a silent baseline");
        check(other.hasNew(yes) && !other.hasNew(other),"first new decision exactly once");
        var again = new BoothAlertPolicy.Enrollment(scope,8);
        check(!again.accepts(first,7) && again.accepts(first,9) && !both.hasNew(both),"fresh baseline on re-enrollment");
        check(new BoothAlertPolicy.Enrollment(BoothAlertPolicy.scope(next),9).accepts(next,10)
                && !second.hasNew(second),"new session starts silently");
        check(!none.hasNew(none),"empty inbox");
        check(yes.hasNew(none) && no.hasNew(none),"accepted or declined");
        check(!yes.decisions.contains("1") && !yes.decisions.equals(second.decisions),"opaque scoped decision");
        check(!yes.hasNew(yes) && !no.hasNew(no),"refresh and relaunch deduplication");
        check(no.hasNew(yes) && other.hasNew(yes),"changed decision or different request, same count");
        check(both.hasNew(yes) && !yes.hasNew(both),"new decisions only, no re-alert after partial acknowledgement");
        check(!none.hasNew(both) && yes.hasNew(none),"read reset permits future unread");
        check(generic.hasNew(none) && !generic.hasNew(generic),"generic count once");
        check(!generic.hasNew(yes) && !yes.hasNew(generic),"no duplicate on details fallback");
        check(BoothAlertPolicy.snapshot(first,2,Set.of("1"),Set.of("1")).decisions.isEmpty(),"ambiguous details");
        check(!BoothAlertPolicy.snapshot(first,-1,Set.of(),Set.of()).hasNew(none),"invalid count");
        check(!BoothAlertPolicy.snapshot("",1,Set.of("1"),Set.of()).hasNew(none),"signed out");
        System.out.println("Booth alert offline policy checks passed: "+count);
    }
}
