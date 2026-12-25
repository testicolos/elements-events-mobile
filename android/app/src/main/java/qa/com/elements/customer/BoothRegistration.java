package qa.com.elements.customer;

import org.json.JSONObject;
import java.net.URL;
import javax.net.ssl.HttpsURLConnection;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;

/** One first-party customer endpoint. Never forward a session to a redirect or a provider. */
final class BoothRegistration {
    private BoothRegistration() {}

    static boolean valid(String token) {
        return token != null && token.matches("[A-Za-z0-9_:-]{32,1024}");
    }

    static boolean post(String cookie,String token,boolean arabic,boolean enabled) throws Exception {
        if (BoothAlertPolicy.scope(cookie).isEmpty() || !valid(token)) return false;
        byte[] data = new JSONObject().put("platform","android").put("token",token)
                .put("language",arabic ? "ar" : "en").put("enabled",enabled)
                .toString().getBytes(StandardCharsets.UTF_8);
        HttpsURLConnection c = (HttpsURLConnection)new URL(Links.SITE + ElementsData.API
                + "booth-notifications").openConnection();
        c.setInstanceFollowRedirects(false);
        c.setUseCaches(false);
        c.setConnectTimeout(3000);
        c.setReadTimeout(4000);
        c.setRequestMethod("POST");
        c.setDoOutput(true);
        c.setRequestProperty("Content-Type","application/json");
        c.setRequestProperty("X-Elements-Booth","1");
        c.setRequestProperty("Cookie",cookie);
        c.setFixedLengthStreamingMode(data.length);
        try {
            try (OutputStream out = c.getOutputStream()) { out.write(data); }
            int status = c.getResponseCode();
            if (status==401) throw new ElementsData.Expired();
            if (status!=200 || c.getContentLengthLong()>8192) return false;
            try (InputStream in=c.getInputStream(); ByteArrayOutputStream body=new ByteArrayOutputStream()) {
                byte[] buffer=new byte[1024];
                for (int n;(n=in.read(buffer))!=-1;) {
                    if (n+body.size()>8192) return false;
                    body.write(buffer,0,n);
                }
                return Boolean.TRUE.equals(new JSONObject(body.toString("UTF-8")).opt("success"));
            }
        } finally { c.disconnect(); }
    }
}
