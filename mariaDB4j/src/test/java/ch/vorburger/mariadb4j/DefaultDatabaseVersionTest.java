/*
 * #%L
 * MariaDB4j
 * %%
 * Copyright (C) 2012 - 2023 Michael Vorburger
 * %%
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 * #L%
 */
package ch.vorburger.mariadb4j;

import static com.google.common.truth.Truth.assertThat;
import static com.google.common.truth.Truth.assertWithMessage;

import ch.vorburger.mariadb4j.springframework.MariaDB4jCoreSpringService;

import org.junit.Test;
import org.springframework.beans.factory.annotation.Value;

import java.lang.reflect.Method;

/**
 * The default MariaDB version is hard-coded in {@link DBConfigurationBuilder}, in {@link
 * MariaDB4jCoreSpringService} and, as {@code maria.db.version}, in the pom that picks the
 * mariaDB4j-db-* artifacts. This checks that all three agree, so that the default version folder
 * exists on the classpath for every bundled OS.
 */
public class DefaultDatabaseVersionTest {

    private static final String[] BUNDLED_OS = {
        DBConfigurationBuilder.LINUX, DBConfigurationBuilder.ALPINE, DBConfigurationBuilder.OSX
    };

    private static final String[] REQUIRED_FILES = {"bin/mariadbd", "bin/mariadb-install-db"};

    @Test
    public void springServiceDefaultMatchesBuilderDefault() throws Exception {
        Method setter = MariaDB4jCoreSpringService.class.getMethod("setDBVersion", String.class);
        String expression = setter.getAnnotation(Value.class).value();
        String springDefault =
                expression.substring(expression.lastIndexOf(':') + 1, expression.length() - 1);

        for (String os : BUNDLED_OS) {
            DBConfigurationBuilder builder = DBConfigurationBuilder.newBuilder();
            builder.setOS(os);
            assertWithMessage("Default DB version for %s", os)
                    .that(builder._getDatabaseVersion())
                    .isEqualTo(springDefault);
        }
    }

    @Test
    public void defaultVersionFolderIsOnTheClasspathForEachOs() {
        ClassLoader classLoader = getClass().getClassLoader();
        for (String os : BUNDLED_OS) {
            DBConfigurationBuilder builder = DBConfigurationBuilder.newBuilder();
            builder.setOS(os);
            String location = builder.getBinariesClassPathLocation();
            assertThat(location).endsWith("/" + builder._getDatabaseVersion() + "/" + os);
            for (String file : REQUIRED_FILES) {
                String resource = location + "/" + file;
                assertWithMessage("Missing classpath resource %s", resource)
                        .that(classLoader.getResource(resource))
                        .isNotNull();
            }
        }
    }
}
