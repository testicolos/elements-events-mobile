package qa.com.elements.customer;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.URL;
import java.net.URLConnection;
import java.net.URLStreamHandler;
import java.nio.charset.StandardCharsets;
import java.security.cert.Certificate;
import javax.net.ssl.HttpsURLConnection;

/** Standalone JVM fixture. Run in its own process because the URL factory is global. */
public final class CheckoutWatchChecks {
    private static final String SESSION = "ee_ticketing_session=" + "a".repeat(64);
    private static final String ID = "11111111-1111-4111-8111-111111111111";
    private static final String RESULT = "https://elements.com.qa/events/payment-return/?id=" + ID + "&lang=en";
    private static final int LIMIT = 262_144;
    private static int checks, opened;
    private static Response next;

    private static void check(boolean ok, String label) {
        if (!ok) throw new AssertionError(label);
        checks++;
    }

    private static final class Response extends HttpsURLConnection {
        int code = 200, reads, closes, disconnects;
        boolean responseError, readError;
        String type = "application/json; charset=UTF-8";
        byte[] body = "{\"state\":\"paid\",\"html\":\"تم الدفع\"}".getBytes(StandardCharsets.UTF_8);
        long declared = -1;

        Response(String url) throws IOException { super(new URL(url)); }
        @Override public String getCipherSuite() { return "fixture"; }
        @Override public Certificate[] getLocalCertificates() { return null; }
        @Override public Certificate[] getServerCertificates() { return null; }
        @Override public boolean usingProxy() { return false; }
        @Override public void connect() { throw new AssertionError("No real connection"); }
        @Override public void disconnect() { disconnects++; }
        @Override public String getContentType() { return type; }
        @Override public long getContentLengthLong() { return declared; }
        @Override public String getHeaderField(String name) {
            return "Location".equalsIgnoreCase(name) ? "https://redirect.invalid/login" : null;
        }
        @Override public int getResponseCode() throws IOException {
            check("GET".equals(getRequestMethod()) && !getDoOutput(), "GET only");
            check(!getInstanceFollowRedirects() && !getUseCaches(), "redirects and cache disabled");
            check(getConnectTimeout()==4000 && getReadTimeout()==8000, "bounded timeouts");
            check(SESSION.equals(getRequestProperty("Cookie")), "exact customer session");
            check("1".equals(getRequestProperty("X-Elements-Status")), "status-only header");
            check("application/json".equals(getRequestProperty("Accept")), "JSON accept");
            check("no-store".equals(getRequestProperty("Cache-Control")), "no-store");
            check("ElementsCustomer/1.0.1".equals(getRequestProperty("User-Agent")), "mobile user agent");
            if (responseError) throw new IOException("fixture transport failure");
            return code;
        }
        @Override public InputStream getInputStream() {
            reads++;
            return new InputStream() {
                final ByteArrayInputStream input = new ByteArrayInputStream(body);
                @Override public int read() throws IOException {
                    if (readError) throw new IOException("fixture stream failure");
                    return input.read();
                }
                @Override public int read(byte[] bytes, int offset, int count) throws IOException {
                    if (readError) throw new IOException("fixture stream failure");
                    return input.read(bytes,offset,count);
                }
                @Override public void close() { closes++; }
            };
        }
    }

    private static String request(Response r, boolean expectFailure, int streams) throws IOException {
        next = r;
        int start = opened;
        try {
            String result = CheckoutWatch.read(r.getURL().toExternalForm(), SESSION);
            check(!expectFailure, "expected read rejection");
            return result;
        } catch (IOException failure) {
            if (!expectFailure) throw failure;
            return null;
        } finally {
            next = null;
            check(opened==start+1 && r.disconnects==1, "one request and disconnect");
            check(r.reads==streams && r.closes==streams, "response stream lifetime");
        }
    }

    private static void rejectBeforeOpen(String url, String session) {
        int start = opened;
        try {
            CheckoutWatch.read(url,session);
            throw new AssertionError("unsafe request accepted");
        } catch (IOException expected) {
            check(opened==start, "invalid input rejected before open");
        }
    }

    public static void main(String[] args) throws Exception {
        URL.setURLStreamHandlerFactory(protocol -> new URLStreamHandler() {
            @Override protected URLConnection openConnection(URL url) {
                opened++;
                Response response = next;
                next = null;
                check(response!=null && "https".equals(protocol)
                        && url.toExternalForm().equals(response.getURL().toExternalForm()),
                        "unexpected URL, follow-up, or redirect");
                return response;
            }
        });
        for (String url : new String[]{null,"",RESULT.replace("https:","http:"),
                RESULT.replace(".qa/",".qa.evil.invalid/"), RESULT.replace(".qa/",".qa:443/"),
                RESULT.replace("elements.com.qa","user@elements.com.qa"), RESULT+"#frag",
                RESULT.replace("payment-return/","cart/"), RESULT+"&extra=1",
                "https://api.skipcash.app/pay/"+ID}) rejectBeforeOpen(url,SESSION);
        for (String session : new String[]{null,"",SESSION+"; invalid=x",SESSION+"\r\nInjected: x",
                SESSION.substring(1)}) rejectBeforeOpen(RESULT,session);

        for (String url : new String[]{RESULT,RESULT.replace("lang=en","lang=ar")}) {
            Response r = new Response(url);
            if (!url.equals(RESULT)) r.type = "Application/JSON";
            check(new String(r.body,StandardCharsets.UTF_8).equals(request(r,false,1)), "UTF-8 status response");
        }
        for (int code : new int[]{401,403,404,301,302,303,307,308}) {
            Response r = new Response(RESULT);
            r.code = code;
            check(request(r,false,0)==null, "stop without following redirect or reading body");
        }
        for (int code : new int[]{204,429,500,503}) {
            Response r = new Response(RESULT);
            r.code = code;
            request(r,true,0);
        }
        for (String mime : new String[]{null,"","text/html","application/jsonp","text/json"}) {
            Response r = new Response(RESULT);
            r.type = mime;
            request(r,true,0);
        }
        Response max = new Response(RESULT);
        max.body = new byte[LIMIT];
        max.declared = LIMIT;
        check(request(max,false,1).length()==LIMIT,"exact byte limit");
        Response large = new Response(RESULT);
        large.declared = LIMIT+1;
        request(large,true,0);
        for (int declared : new int[]{-1,10}) {
            Response streamed = new Response(RESULT);
            streamed.body = new byte[LIMIT+1];
            streamed.declared = declared;
            request(streamed,true,1);
        }
        Response failed = new Response(RESULT);
        failed.responseError = true;
        request(failed,true,0);
        Response interrupted = new Response(RESULT);
        interrupted.readError = true;
        request(interrupted,true,1);
        System.out.println("PASS "+checks+" checkout observer assertions, "+opened+" simulated requests");
    }
}
